/// The command `cadence infra export`.
library;

import 'dart:convert';
import 'dart:io';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';
import 'templates/infra_templates.dart';

part 'infra_layout.dart';

/// Gives the source of the runner of `cadence infra export` for the [config].
///
/// The runner builds the app as [runnerSource] tells. The result has `issues`, `routes`, `queues` and `jobs`:
///
/// - Each route has `endpoint`, `method`, `path`, `routeKey`, `authentication`, `scopes`, `streams` and
///   `rateLimits`. Each limit has `name`, `key`, `limit`, `kind`, and `perSeconds` or `every`. The list does not
///   have a `concurrent` limit, because each process counts it.
/// - Each queue has `name` and `concurrency`.
/// - Each job has `name`, `queue`, `timeoutSeconds` and `maxAttempts`. A scheduled job also has `schedule`: the
///   `cron` expression, the `every` seconds or the `at` times, and the `zone`.
String infraRunnerSource(CadenceConfig config) => runnerSource(
  config,
  body: _infraRunnerSourceText,
);

/// The text of [infraRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _infraRunnerSourceText = r'''
Map<String, Object?> _run(App<Object?, Object?> app) {
  final registry = app.jobRegistry;
  final queues = <String, int>{
    for (final job in registry.jobs) job.queue.name: registry.optionsOf(job.queue).concurrency,
    for (final MapEntry(:key, :value) in registry.queues.entries) key.name: value.concurrency,
  };
  final endpoints = {for (final route in app.routes) route.endpoint.name: route.endpoint};
  return {
    'issues': const <Object?>[],
    'routes': [
      for (final entry in app.describe().routes)
        {
          'endpoint': entry.endpoint,
          'method': entry.method.value,
          'path': entry.path,
          'routeKey': endpoints[entry.endpoint]?.routeKey,
          'authentication': entry.authentication.name,
          'scopes': [...entry.scopes],
          'streams': entry.streams,
          'rateLimits': [
            for (final limit in (endpoints[entry.endpoint]?.rateLimits ?? const <RateLimit>[]).whereType<WindowLimit>())
              {
                  'name': limit.name,
                  'key': limit.key.name,
                  'limit': limit.limit,
                  'kind': limit.kind.name,
                  if (limit.per case final per?) 'perSeconds': per.inSeconds,
                  if (limit.every case final every?) 'every': every.name,
                },
          ],
        },
    ],
    'queues': [
      for (final MapEntry(:key, :value) in queues.entries) {'name': key, 'concurrency': value},
    ],
    'jobs': [
      for (final job in registry.jobs)
        {
          'name': job.name,
          'queue': job.queue.name,
          'timeoutSeconds': job.timeout.inSeconds,
          'maxAttempts': job.retry.maxAttempts,
          if (job is ScheduledJob<Object?>)
            'schedule': switch (job.schedule) {
              CronSchedule(:final expression, :final zone) => {'cron': expression, 'zone': zone},
              EverySchedule(:final interval) => {'every': interval.inSeconds, 'zone': 'UTC'},
              AtSchedule(:final times, :final zone) => {'at': times, 'zone': zone},
              final other => {'unknown': '$other', 'zone': 'UTC'},
            },
        },
    ],
  };
}
''';

/// The formats of `cadence infra export`.
enum InfraFormat {
  /// The JSON export only.
  json,

  /// The JSON export and the CDK construct `cadence_infra.ts`.
  cdk,

  /// The JSON export and the Terraform module `cadence_infra.tf`.
  terraform,
}

/// Runs `cadence infra export --format <format>` for the [config] of the service in [directory], and gives the exit
/// code.
///
/// The command builds the app with the tooling root, and makes the export: what the infrastructure needs as JSON.
///
/// - With [InfraFormat.json] and no [outDirectory], the command writes the export to [out].
/// - Else the command writes [infraJsonFile] to [outDirectory], and with [InfraFormat.cdk] or
///   [InfraFormat.terraform] also the template that reads it. The default [outDirectory] is `infra` in [directory].
///
/// The export has:
///
/// - `functions`: the Lambda layout of `lambda.functions`. Each function has its `routes`. Each route
///   has the `routeKey`, the `authentication` and the `scopes` of the authorizer, `streams`, and the `rateLimits`.
/// - `queues`: each job queue. A queue has the `visibilityTimeoutSeconds`, which is the longest timeout of its jobs.
///   It also has the `maxReceiveCount` of its dead-letter queue, which is the most attempts of its jobs.
/// - `schedules`: each scheduled job, with the `expressions` of EventBridge Scheduler and the `zone`.
///
/// The exit code is:
///
/// - [exitOk] if the command wrote the export.
/// - [exitProblem] if one of these occurs:
///   - the build has issues, or the runner gives no result;
///   - the layout does not agree with the routes;
///   - a template cannot express a schedule;
///   - a file cannot be written.
/// - [exitConfig] if a function of the configuration does not agree with its contract.
///
/// This method does not throw.
Future<int> infraExport(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink out,
  required StringSink err,
  InfraFormat format = .json,
  String? outDirectory,
}) async {
  final (result, code) = await runRunner(
    config,
    'infra',
    infraRunnerSource(config),
    directory: directory,
    runner: runner,
    err: err,
  );
  if (result == null) return code;
  if (buildFailed(err, result, 'there is no export')) return exitProblem;
  final export = _exportOf(config, result, err);
  if (export == null) return exitProblem;
  final text = const JsonEncoder.withIndent('  ').convert(export);
  if (format == .json && outDirectory == null) {
    out.writeln(text);
    return exitOk;
  }
  if (format != .json && !_expressed(export, err)) return exitProblem;
  final folder = Directory(outDirectory ?? '${directory.path}${Platform.pathSeparator}infra');
  return _writeExport(folder, _filesOf(format, text), out: out, err: err);
}

/// Gives the export of the [result]: the functions, the queues and the schedules.
///
/// If the functions of the [config] do not agree with the routes, writes the problems to [err] and gives `null`.
Map<String, Object?>? _exportOf(CadenceConfig config, Map<String, Object?> result, StringSink err) {
  final routes = objectsOf(result['routes']);
  final problems = <String>[];
  final functions = layout(config.lambdaFunctions, [
    for (final route in routes) '${route['endpoint'] ?? ''}',
  ], problems);
  if (problems.isNotEmpty) {
    err.writeln('The lambda.functions of ${CadenceConfig.fileName} do not agree with the routes:');
    for (final problem in problems) {
      err.writeln('  - $problem');
    }
    return null;
  }
  final jobs = objectsOf(result['jobs']);
  return {
    'functions': _functionsOf(functions, routes),
    'queues': _queuesOf(objectsOf(result['queues']), jobs),
    'schedules': _schedulesOf(jobs),
  };
}

/// Gives each of the [functions] with its [routes].
List<Map<String, Object?>> _functionsOf(Map<String, Set<String>> functions, List<Map<String, Object?>> routes) => [
  for (final MapEntry(:key, :value) in functions.entries)
    {
      'name': key,
      'routes': [
        for (final route in routes)
          if (value.contains(route['endpoint'])) route,
      ],
    },
];

/// Gives each of the [queues], with the longest timeout and the most attempts of its [jobs].
List<Map<String, Object?>> _queuesOf(List<Map<String, Object?>> queues, List<Map<String, Object?>> jobs) => [
  for (final queue in queues)
    {
      'name': queue['name'],
      'concurrency': queue['concurrency'],
      'visibilityTimeoutSeconds': _most(jobs, queue['name'], 'timeoutSeconds'),
      'maxReceiveCount': _most(jobs, queue['name'], 'maxAttempts'),
    },
];

/// Gives the schedule of each of the [jobs] that has a schedule, with its expressions of EventBridge Scheduler.
List<Map<String, Object?>> _schedulesOf(List<Map<String, Object?>> jobs) => [
  for (final job in jobs)
    if (job['schedule'] case final Map<String, Object?> schedule)
      {
        'job': job['name'],
        'queue': job['queue'],
        'zone': schedule['zone'],
        'expressions': schedulerExpressions(schedule),
        'declared': schedule,
      },
];

/// Gives whether EventBridge Scheduler can express each schedule of the [export]. If not, writes the jobs to [err].
bool _expressed(Map<String, Object?> export, StringSink err) {
  final unexpressed = [
    for (final schedule in objectsOf(export['schedules']))
      if (schedule['expressions'] == null) schedule['job'],
  ];
  if (unexpressed.isEmpty) return true;
  err.writeln('EventBridge Scheduler cannot express the schedules of these jobs: ${unexpressed.join(', ')}.');
  return false;
}

/// Gives the files of the export in the [format]: the JSON [text], and the template of the format.
Map<String, String> _filesOf(InfraFormat format, String text) => {
  infraJsonFile: '$text\n',
  if (format == .cdk) 'cadence_infra.ts': cdkTemplate.trimLeft(),
  if (format == .terraform) 'cadence_infra.tf': terraformTemplate.trimLeft(),
};

/// Writes the [files] to the [folder], and gives the exit code.
Future<int> _writeExport(
  Directory folder,
  Map<String, String> files, {
  required StringSink out,
  required StringSink err,
}) async {
  try {
    await folder.create(recursive: true);
    for (final MapEntry(:key, :value) in files.entries) {
      await File('${folder.path}${Platform.pathSeparator}$key').writeAsString(value);
      out.writeln('Wrote ${folder.path}${Platform.pathSeparator}$key.');
    }
  } on Object catch (error) {
    err.writeln('The export was not written to ${folder.path}: $error');
    return exitProblem;
  }
  return exitOk;
}

/// The largest [field] of the [jobs] of the [queue], or `null` if the queue has no job.
int? _most(List<Map<String, Object?>> jobs, Object? queue, String field) {
  final values = [
    for (final job in jobs)
      if (job[field] case final int value when job['queue'] == queue) value,
  ];
  return values.isEmpty ? null : values.reduce((a, b) => a > b ? a : b);
}
