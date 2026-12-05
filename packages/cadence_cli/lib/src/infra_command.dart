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
      return _cronExpression(cron);
    case {'every': final int seconds}:
      if (seconds < Duration.secondsPerMinute || seconds % Duration.secondsPerMinute != 0) return null;
      final minutes = seconds ~/ Duration.secondsPerMinute;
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

/// Gives the expression of EventBridge Scheduler for the [cron] expression, or `null` if it cannot express it.
List<String>? _cronExpression(String cron) {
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

/// Gives the endpoints of each function of the [declared] layout, and adds each problem to [problems].
///
/// If [declared] is empty, the function `app` has each of the [endpoints]. A problem is an endpoint name that is
/// not a route, an endpoint in two functions, or a route in no function.
Map<String, Set<String>> layout(Map<String, List<String>> declared, List<String> endpoints, List<String> problems) {
  if (declared.isEmpty) return {'app': endpoints.toSet()};
  final plan = _Layout(endpoints.toSet(), problems);
  for (final MapEntry(:key, :value) in declared.entries) {
    plan.declare(key, value);
  }
  final rest = [
    for (final MapEntry(:key, :value) in declared.entries)
      if (value case ['*']) key,
  ].lastOrNull;
  plan.placeRest(endpoints, rest);
  return plan.functions;
}

/// The endpoints of each function of a layout, while [layout] makes it.
final class _Layout {
  _Layout(this.known, this.problems);

  /// The endpoints of the app.
  final Set<String> known;

  /// The problems of the layout.
  final List<String> problems;

  /// The function of each endpoint that a function names.
  final owner = <String, String>{};

  /// The endpoints of each function.
  final functions = <String, Set<String>>{};

  /// Adds the function [name] with the endpoints that it [names]. The name `*` gives the function no endpoint here.
  void declare(String name, List<String> names) {
    final endpoints = functions[name] = {};
    if (names case ['*']) return;
    for (final endpoint in names) {
      if (!known.contains(endpoint)) {
        problems.add('the function $name names $endpoint, which is not an endpoint of the app');
      } else if (owner[endpoint] case final other?) {
        problems.add('the endpoint $endpoint is in the functions $other and $name');
      } else {
        owner[endpoint] = name;
        endpoints.add(endpoint);
      }
    }
  }

  /// Adds each of the [endpoints] that no function names to the function [rest]. If [rest] is `null`, adds a problem.
  void placeRest(List<String> endpoints, String? rest) {
    for (final name in endpoints.where((name) => !owner.containsKey(name))) {
      if (rest == null) {
        problems.add("the endpoint $name is in no function. Add it to a function, or give a function '*'");
      } else {
        functions[rest]!.add(name);
      }
    }
  }
}
