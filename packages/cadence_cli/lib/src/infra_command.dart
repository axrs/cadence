/// The command `cadence infra export`.
library;

import 'dart:convert';
import 'dart:io';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';
import 'templates/infra_templates.dart';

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
            for (final limit in endpoints[entry.endpoint]?.rateLimits ?? const <RateLimit>[])
              if (limit.limit case final count? when !limit.isConcurrent)
                {
                  'name': limit.name,
                  'key': limit.key?.name,
                  'limit': count,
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

/// Gives the EventBridge Scheduler expressions of a [schedule] of the infra runner, or `null` if the scheduler cannot
/// express it.
///
/// - A cron expression `m h dom mon dow` becomes `cron(m h dom mon dow *)`. One of the two days must be `?`. If both
///   days have a value, the result is `null`. The days of the week become the names `SUN` to `SAT`.
/// - An interval of whole minutes becomes `rate(n minutes)`.
/// - Each time of an `at` schedule becomes one `cron` expression.
List<String>? schedulerExpressions(Map<String, Object?> schedule) {
  switch (schedule) {
    case {'cron': final String cron}:
      final fields = cron.trim().split(RegExp(r'\s+'));
      if (fields.length != 5) return null;
      var [minute, hour, day, month, weekday] = fields;
      if (weekday == '*') {
        weekday = '?';
      } else if (day == '*') {
        day = '?';
      } else {
        return null;
      }
      return ['cron($minute $hour $day $month ${_weekdays(weekday)} *)'];
    case {'every': final int seconds}:
      if (seconds < 60 || seconds % 60 != 0) return null;
      final minutes = seconds ~/ 60;
      return ['rate($minutes ${minutes == 1 ? 'minute' : 'minutes'})'];
    case {'at': final List<Object?> times}:
      return [
        for (final time in times.whereType<String>())
          'cron(${int.parse(time.substring(3))} ${int.parse(time.substring(0, 2))} * * ? *)',
      ];
    default:
      return null;
  }
}

const _days = ['SUN', 'MON', 'TUE', 'WED', 'THU', 'FRI', 'SAT', 'SUN'];

/// Gives the [field] of the days of the week with names, because EventBridge counts the days from 1 and cron from 0.
String _weekdays(String field) =>
    // The pattern gives a digit from 0 to 7, and the list has eight names.
    // ignore: avoid-unsafe-collection-methods
    field.replaceAllMapped(RegExp(r'(?<![/\d])([0-7])(?!\d)'), (match) => _days[int.parse(match[1]!)]);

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
  final issues = objectsOf(result['issues']);
  if (issues.isNotEmpty) {
    err.writeln('App.build found ${issues.length} issue(s), so there is no export:');
    writeIssues(err, issues);
    return exitProblem;
  }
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
    return exitProblem;
  }
  final jobs = objectsOf(result['jobs']);
  final export = {
    'functions': [
      for (final MapEntry(:key, :value) in functions.entries)
        {
          'name': key,
          'routes': [
            for (final route in routes)
              if (value.contains(route['endpoint'])) route,
          ],
        },
    ],
    'queues': [
      for (final queue in objectsOf(result['queues']))
        {
          'name': queue['name'],
          'concurrency': queue['concurrency'],
          'visibilityTimeoutSeconds': _most(jobs, queue['name'], 'timeoutSeconds'),
          'maxReceiveCount': _most(jobs, queue['name'], 'maxAttempts'),
        },
    ],
    'schedules': [
      for (final job in jobs)
        if (job['schedule'] case final Map<String, Object?> schedule)
          {
            'job': job['name'],
            'queue': job['queue'],
            'zone': schedule['zone'],
            'expressions': schedulerExpressions(schedule),
            'declared': schedule,
          },
    ],
  };
  final text = const JsonEncoder.withIndent('  ').convert(export);
  if (format == .json && outDirectory == null) {
    out.writeln(text);
    return exitOk;
  }
  if (format != .json) {
    final unexpressed = [
      for (final schedule in objectsOf(export['schedules']))
        if (schedule['expressions'] == null) schedule['job'],
    ];
    if (unexpressed.isNotEmpty) {
      err.writeln('EventBridge Scheduler cannot express the schedules of these jobs: ${unexpressed.join(', ')}.');
      return exitProblem;
    }
  }
  final folder = Directory(outDirectory ?? '${directory.path}${Platform.pathSeparator}infra');
  final files = {
    infraJsonFile: '$text\n',
    if (format == .cdk) 'cadence_infra.ts': cdkTemplate.trimLeft(),
    if (format == .terraform) 'cadence_infra.tf': terraformTemplate.trimLeft(),
  };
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
      if (job['queue'] == queue && job[field] is int) job[field]! as int,
  ];
  return values.isEmpty ? null : values.reduce((a, b) => a > b ? a : b);
}

/// Gives the endpoints of each function of the [declared] layout, and adds each problem to [problems].
///
/// If [declared] is empty, the function `app` has each of the [endpoints]. A problem is an endpoint name that is
/// not a route, an endpoint in two functions, or a route in no function.
Map<String, Set<String>> layout(Map<String, List<String>> declared, List<String> endpoints, List<String> problems) {
  if (declared.isEmpty) return {'app': endpoints.toSet()};
  final known = endpoints.toSet();
  final owner = <String, String>{};
  final functions = <String, Set<String>>{};
  String? rest;
  for (final MapEntry(:key, :value) in declared.entries) {
    functions[key] = {};
    if (value case ['*']) {
      rest = key;
      continue;
    }
    for (final name in value) {
      if (!known.contains(name)) {
        problems.add('the function $key names $name, which is not an endpoint of the app');
      } else if (owner[name] case final other?) {
        problems.add('the endpoint $name is in the functions $other and $key');
      } else {
        owner[name] = key;
        functions[key]!.add(name);
      }
    }
  }
  for (final name in endpoints.where((name) => !owner.containsKey(name))) {
    if (rest == null) {
      problems.add("the endpoint $name is in no function. Add it to a function, or give a function '*'");
    } else {
      functions[rest]!.add(name);
    }
  }
  return functions;
}
