/// The command `cadence job list`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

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
  if (buildFailed(err, result, 'there is no listing of the jobs')) return exitProblem;
  if (json) {
    _writeJson(out, result);
    return exitOk;
  }
  _writeList(out, objectsOf(result['queues']), objectsOf(result['jobs']));
  return exitOk;
}

/// Writes the time, the queues and the jobs of the [result] as one JSON object.
void _writeJson(StringSink out, Map<String, Object?> result) => out.writeln(
  const JsonEncoder.withIndent(
    '  ',
  ).convert({'now': result['now'], 'queues': result['queues'], 'jobs': result['jobs']}),
);

/// Writes the [queues], and then each of the [all] jobs on one line, with its schedule.
void _writeList(StringSink out, List<Map<String, Object?>> queues, List<Map<String, Object?>> all) {
  if (all.isEmpty) {
    out.writeln('The app has no jobs.');
    return;
  }
  _writeQueues(out, queues);
  out.writeln('Jobs:');
  final width = all.fold(0, (width, job) => max(width, '${job['name'] ?? ''}'.length));
  for (final job in all) {
    out.writeln(
      [
        '  ${'${job['name'] ?? ''}'.padRight(width)}',
        'queue ${job['queue'] ?? '-'}',
        'timeout ${_duration(job['timeout'])}',
        'attempts ${job['maxAttempts'] ?? '-'}',
      ].join('  '),
    );
    _writeSchedule(out, job);
  }
}

/// Writes each of the [queues] on one line, with its concurrency.
void _writeQueues(StringSink out, List<Map<String, Object?>> queues) {
  out.writeln('Queues:');
  for (final queue in queues) {
    out.writeln('  ${queue['name'] ?? ''}  concurrency ${queue['concurrency'] ?? '-'}');
  }
}

/// Writes the schedule of the [job] and its next slots, if the job has a schedule.
void _writeSchedule(StringSink out, Map<String, Object?> job) {
  if (job['schedule'] case final String schedule) {
    out.writeln('    $schedule, overlap ${job['overlap'] ?? '-'}, catch up ${job['catchUp'] ?? '-'}');
    final next = objectsOf(job['next']);
    if (next.isEmpty) out.writeln('    no slot in the next five years');
    for (final slot in next) {
      out.writeln('    next ${slot['local'] ?? '-'} ${job['zone'] ?? '-'} (${slot['utc'] ?? '-'})');
    }
  }
}

/// Gives the text of a time in [milliseconds], with the largest unit that divides it.
String _duration(Object? milliseconds) {
  if (milliseconds is! int) return '${milliseconds ?? '-'}';
  for (final (size, unit) in const [(3600000, 'h'), (60000, 'm'), (1000, 's')]) {
    if (milliseconds >= size && milliseconds % size == 0) return '${milliseconds ~/ size}$unit';
  }
  return '${milliseconds}ms';
}
