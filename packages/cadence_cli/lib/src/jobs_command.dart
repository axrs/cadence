/// The command `cadence job list`.
library;

import 'dart:convert';
import 'dart:io';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';

/// Runs `cadence job list` for the [config] of the service in [directory], and gives the exit code.
///
/// The command builds the app with the tooling root, and writes its jobs and their queues to [out]. For each job,
/// the command writes the queue, the timeout and the maximum number of attempts. For a scheduled job, it also writes
/// the schedule, the overlap rule and the next three slots. Each slot has the time in the zone of the schedule and
/// the time in UTC.
///
/// If [json] is `true`, writes the result of the runner as JSON. Else writes it as text.
///
/// The exit code is:
///
/// - [exitOk] if the app builds.
/// - [exitProblem] if the build has issues, or the runner gives no result.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> jobs(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  bool json = false,
}) async {
  final (result, code) = await runRunner(
    config,
    'jobs',
    jobsRunnerSource(config),
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;
  final issues = objectsOf(result['issues']);
  if (issues.isNotEmpty) {
    err.writeln('App.build found ${issues.length} issue(s), so there is no listing of the jobs:');
    writeIssues(err, issues);
    return exitProblem;
  }
  if (json) {
    out.writeln(
      const JsonEncoder.withIndent('  ').convert({
        'now': result['now'],
        'queues': result['queues'],
        'jobs': result['jobs'],
      }),
    );
    return exitOk;
  }
  final all = objectsOf(result['jobs']);
  if (all.isEmpty) {
    out.writeln('The app has no jobs.');
    return exitOk;
  }
  out.writeln('Queues:');
  for (final queue in objectsOf(result['queues'])) {
    out.writeln('  ${queue['name'] ?? ''}  concurrency ${queue['concurrency'] ?? '-'}');
  }
  out.writeln('Jobs:');
  final width = all.fold(
    0,
    (width, job) => '${job['name'] ?? ''}'.length > width ? '${job['name'] ?? ''}'.length : width,
  );
  for (final job in all) {
    out.writeln(
      [
        '  ${'${job['name'] ?? ''}'.padRight(width)}',
        'queue ${job['queue'] ?? '-'}',
        'timeout ${_duration(job['timeout'])}',
        'attempts ${job['maxAttempts'] ?? '-'}',
      ].join('  '),
    );
    if (job['schedule'] case final String schedule) {
      out.writeln('    $schedule, overlap ${job['overlap'] ?? '-'}, catch up ${job['catchUp'] ?? '-'}');
      final next = objectsOf(job['next']);
      if (next.isEmpty) out.writeln('    no slot in the next five years');
      for (final slot in next) {
        out.writeln('    next ${slot['local'] ?? '-'} ${job['zone'] ?? '-'} (${slot['utc'] ?? '-'})');
      }
    }
  }
  return exitOk;
}

/// Gives the text of a time in [milliseconds], with the largest unit that divides it.
String _duration(Object? milliseconds) {
  if (milliseconds is! int) return '${milliseconds ?? '-'}';
  for (final (size, unit) in const [(3600000, 'h'), (60000, 'm'), (1000, 's')]) {
    if (milliseconds >= size && milliseconds % size == 0) return '${milliseconds ~/ size}$unit';
  }
  return '${milliseconds}ms';
}
