/// The command `cadence infra export`.
library;

import 'dart:convert';
import 'dart:io';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'runner_result.dart';
import 'templates/deploy_policy.dart';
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
          'socket': endpoints[entry.endpoint]?.isSocket ?? false,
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
    'pathVersions': app.versions.sources.any((source) => source is PathVersion),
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
/// - With [InfraFormat.terraform], the command also writes [deployPolicyFile]: the IAM policy that a user needs to
///   apply and destroy the module. The `name` of [names] is the prefix of the resources in the policy. The default
///   is `*`. With a `suffix`, each name in the policy also ends with `-<suffix>`.
///   If [wildcardPolicy] is `true`, the policy gives all the actions of each service. See [deployPolicyOf].
///   It also writes [boundaryPolicyFile]: the permissions boundary of the roles. See [boundaryPolicyOf].
///
/// The export has:
///
/// - `functions`: the Lambda layout of `lambda.functions`. Each function has its `routes`. Each route
///   has the `routeKey`, the `authentication` and the `scopes` of the authorizer, `streams`, and the `rateLimits`.
///   A socket endpoint has no HTTP route.
/// - `webSocketApis`: one API Gateway WebSocket API for each socket endpoint. An API has its
///   `routeSelectionExpression`, its `routes` with the `function` of each route, and the `queryParameters` that give
///   the path parameters. Its `environment` gives `CADENCE_SOCKET_ENDPOINT` to the function.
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
  ResourceNames names = (name: '*', suffix: ''),
  bool wildcardPolicy = false,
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
  return _writeExport(
    folder,
    _filesOf(format, text, _policiesOf(export, names, wildcard: wildcardPolicy)),
    out: out,
    err: err,
  );
}

/// Gives the export of the [result]: the functions, the WebSocket APIs, the queues and the schedules.
///
/// If the functions of the [config] do not agree with the routes, writes the problems to [err] and gives `null`.
Map<String, Object?>? _exportOf(CadenceConfig config, Map<String, Object?> result, StringSink err) {
  final routes = objectsOf(result['routes']);
  final functions = _checkedLayout(config, routes, err);
  if (functions == null) return null;
  final jobs = objectsOf(result['jobs']);
  return {
    'functions': _functionsOf(
      functions,
      _gatewayRoutesOf([
        for (final route in routes)
          if (route['socket'] != true) route,
      ], pathVersions: result['pathVersions'] == true),
    ),
    'webSocketApis': _webSocketApisOf(functions, routes),
    'queues': _queuesOf(objectsOf(result['queues']), jobs),
    'schedules': _schedulesOf(jobs),
  };
}

/// Gives the functions of the layout, or `null` after it writes each problem of the layout to [err].
Map<String, Set<String>>? _checkedLayout(CadenceConfig config, List<Map<String, Object?>> routes, StringSink err) {
  final problems = <String>[];
  final functions = layout(config.lambdaFunctions, [
    for (final route in routes) '${route['endpoint'] ?? ''}',
  ], problems);
  problems.addAll(_sharedSockets(functions, routes));
  if (problems.isEmpty) return functions;
  err.writeln('The lambda.functions of ${CadenceConfig.fileName} do not agree with the routes:');
  for (final problem in problems) {
    err.writeln('  - $problem');
  }
  return null;
}

/// Gives a problem for each function with more than one socket endpoint. A function serves one socket endpoint,
/// because its WebSocket API has no path.
List<String> _sharedSockets(Map<String, Set<String>> functions, List<Map<String, Object?>> routes) {
  final sockets = {
    for (final route in routes)
      if (route['socket'] == true) '${route['endpoint']}',
  };
  return [
    for (final MapEntry(:key, :value) in functions.entries)
      if (value.where(sockets.contains).toList() case [final first, final second, ...])
        'the function $key serves the socket endpoints $first and $second. Give each socket endpoint its own function',
  ];
}

/// Gives one WebSocket API for each socket endpoint: its routes, the function of each route, and the query
/// parameters that give the path parameters.
List<Map<String, Object?>> _webSocketApisOf(Map<String, Set<String>> functions, List<Map<String, Object?>> routes) => [
  for (final route in routes)
    if (route['socket'] == true)
      {
        'endpoint': route['endpoint'],
        'routeSelectionExpression': r'$request.body.action',
        'routes': [
          for (final key in const [r'$connect', r'$default', r'$disconnect'])
            {'routeKey': key, 'function': _functionOf(functions, route['endpoint'])},
        ],
        'authentication': route['authentication'],
        'queryParameters': _pathParametersOf('${route['path']}'),
        'environment': {'CADENCE_SOCKET_ENDPOINT': route['endpoint']},
      },
];

String? _functionOf(Map<String, Set<String>> functions, Object? endpoint) => [
  for (final MapEntry(:key, :value) in functions.entries)
    if (value.contains(endpoint)) key,
].firstOrNull;

/// Gives the names of the path parameters of the [path], for example `room` of `/chat/{room}`.
List<String> _pathParametersOf(String path) => [
  for (final segment in path.split('/'))
    if (segment.startsWith('{') && segment.endsWith('}'))
      segment.substring(1, segment.length - 1)
    else if (segment.startsWith(':'))
      segment.substring(1),
];

/// Gives one route of API Gateway for each distinct route key of the [routes].
///
/// Two versions of an endpoint can have one route key. If their authentication or their scopes differ, the route
/// has no authorizer, and the app checks each version. If [pathVersions] is `true`, each route also has a copy with
/// the version as the first segment of the path: `GET /{cadenceVersion}/products`. Each route has `versioned`.
List<Map<String, Object?>> _gatewayRoutesOf(List<Map<String, Object?>> routes, {required bool pathVersions}) {
  final byKey = <String, List<Map<String, Object?>>>{};
  for (final route in routes) {
    (byKey['${route['routeKey']}'] ??= []).add(route);
  }
  final distinct = [for (final same in byKey.values) _merged(same)];
  return [...distinct, if (pathVersions) ...distinct.map(_versioned)];
}

/// Gives one route for the [same] routes of one route key.
Map<String, Object?> _merged(List<Map<String, Object?>> same) {
  final [first, ...rest] = same;
  final scopes = {...?(first['scopes'] as List<Object?>?)};
  final agree = rest.every(
    (route) =>
        route['authentication'] == first['authentication'] &&
        {...?(route['scopes'] as List<Object?>?)}.length == scopes.length &&
        scopes.containsAll({...?(route['scopes'] as List<Object?>?)}),
  );
  return {
    ...first,
    'versioned': false,
    if (!agree) ...{'authentication': 'none', 'scopes': const <String>[]},
  };
}

/// Gives the copy of the [route] with the version as the first segment of its path.
Map<String, Object?> _versioned(Map<String, Object?> route) {
  final path = '${route['path']}' == '/' ? '' : '${route['path']}';
  return {
    ...route,
    'path': '/{cadenceVersion}$path',
    'routeKey': '${route['method']} /{cadenceVersion}$path',
    'versioned': true,
  };
}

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

/// Gives the policies of the Terraform module, by the name of their file: the policy to deploy and the boundary.
Map<String, Map<String, Object?>> _policiesOf(
  Map<String, Object?> export,
  ResourceNames names, {
  required bool wildcard,
}) => {
  deployPolicyFile: deployPolicyOf(export, name: names.name, suffix: names.suffix, wildcard: wildcard),
  boundaryPolicyFile: boundaryPolicyOf(name: names.name, suffix: names.suffix),
};

/// Gives the files of the export in the [format]: the JSON [text], and the template of the format. With Terraform,
/// the files also have the [policies], by the name of their file.
Map<String, String> _filesOf(InfraFormat format, String text, Map<String, Map<String, Object?>> policies) => {
  infraJsonFile: '$text\n',
  if (format == .cdk) 'cadence_infra.ts': cdkTemplate.trimLeft(),
  if (format == .terraform) 'cadence_infra.tf': terraformTemplate.trimLeft(),
  if (format == .terraform)
    for (final MapEntry(key: file, value: policy) in policies.entries)
      file: '${const JsonEncoder.withIndent('  ').convert(policy)}\n',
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
