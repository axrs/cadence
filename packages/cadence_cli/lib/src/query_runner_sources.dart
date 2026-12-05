part of 'app_runner.dart';

/// Gives the source of the runner of `cadence routes` for the [config].
///
/// The runner builds the app as [runnerSource] tells, and gives the `RouteListing` of `App.describe`. If [anonymous]
/// is `true`, the listing has only the routes that an anonymous caller can call. The result has `issues`, `listing`
/// (the listing as Data) and `text` (the listing as a table).
String routesRunnerSource(CadenceConfig config, {bool anonymous = false}) => runnerSource(
  config,
  body:
      '''
Map<String, Object?> _run(App<Object?, Object?> app) {
  final all = app.describe();
  final listing = ${anonymous ? 'RouteListing(all.anonymous, warnings: all.warnings)' : 'all'};
  return {'issues': const <Object?>[], 'listing': listing.toData(), 'text': '\$listing'};
}
''',
);

/// Gives the source of the runner of `cadence openapi` and `cadence contracts` for the [config].
///
/// The runner builds the app as [runnerSource] tells. The result has `issues`, `namespace`, `mediaTypes`, `routes`,
/// `versions` and `events`. The `namespace` is the namespace of `App.build`, and the snapshots have the codes in it.
/// The `mediaTypes` are the media types of the codecs of the app. The `routes` are the entries of `App.describe`. The `versions` have the contract snapshot of each
/// known version, as Data, by the name of the version. The `versioning` has the result of `openApiVersioning` for each
/// version, by the name of the version. The `events` are the outbox and analytics routes of the
/// effects, with their name, delivery and schema. The package of the service must have `cadence_test` as a
/// dependency or as a dev dependency.
String exportRunnerSource(CadenceConfig config) => runnerSource(
  config,
  imports: const ['package:cadence_test/cadence_test.dart'],
  body: _exportRunnerSourceText,
);

/// The text of [exportRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _exportRunnerSourceText = r'''
Map<String, Object?> _run(App<Object?, Object?> app) => {
  'issues': const <Object?>[],
  'namespace': app.namespace,
  'mediaTypes': [for (final codec in app.codecs.codecs) codec.mediaType.essence],
  'routes': app.describe().toData()['routes'],
  'versions': {
    for (final version in app.versions.known)
      '$version': jsonDecode(contractSnapshot(app.routes, version: version, effects: app.effectRegistry, namespace: app.namespace)),
  },
  'versioning': {
    for (final version in app.versions.known) '$version': openApiVersioning(app.versions, version),
  },
  'events': [
    for (final route in app.effectRegistry.routes)
      if (route.describe() ?? route.describeAnalytics() case final schema?)
        {
          'name': route.name,
          'delivery': route.delivery.name,
          'topic': ?route.topic,
          'analytics': route.describeAnalytics() != null,
          'schema': schema.toData(),
        },
  ],
};
''';

/// Gives the source of the runner of `cadence job list` for the [config].
///
/// The runner builds the app as [runnerSource] tells. The result has `issues`, `now`, `queues` and `jobs`:
///
/// - `now` is the time of the run, in UTC.
/// - Each queue has its `name` and its `concurrency`.
/// - Each job has its `name`, `queue`, `timeout` (in milliseconds) and `maxAttempts`.
/// - A scheduled job also has `schedule`, `zone`, `overlap`, `catchUp` and `next`. The `next` list has the next
///   [count] slots. Each slot has the time in UTC and the time in the zone of the schedule.
String jobsRunnerSource(CadenceConfig config, {int count = 3}) => runnerSource(
  config,
  imports: const ['package:timezone/data/latest_all.dart as tz_data', 'package:timezone/timezone.dart as tz'],
  body: _jobsRunnerSourceText.replaceAll('{{count}}', '$count'),
);

/// The text of [jobsRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _jobsRunnerSourceText = '''
const _count = {{count}};

Map<String, Object?> _run(App<Object?, Object?> app) {
  tz_data.initializeTimeZones();
  final now = DateTime.now().toUtc();
  final registry = app.jobRegistry;
  final queues = <String, int>{
    for (final job in registry.jobs) job.queue.name: registry.optionsOf(job.queue).concurrency,
    for (final MapEntry(:key, :value) in registry.queues.entries) key.name: value.concurrency,
  };
  return {
    'issues': const <Object?>[],
    'now': now.toIso8601String(),
    'queues': [
      for (final MapEntry(:key, :value) in queues.entries) {'name': key, 'concurrency': value},
    ],
    'jobs': [for (final job in registry.jobs) _job(job, now)],
  };
}

Map<String, Object?> _job(Job<Object?, Object?> job, DateTime now) => {
  'name': job.name,
  'queue': job.queue.name,
  'timeout': job.timeout.inMilliseconds,
  'maxAttempts': job.retry.maxAttempts,
  if (job is ScheduledJob<Object?>) ..._scheduled(job, now),
};

Map<String, Object?> _scheduled(ScheduledJob<Object?> job, DateTime now) {
  final zone = switch (job.schedule) {
    CronSchedule(:final zone) || AtSchedule(:final zone) => zone,
    _ => 'UTC',
  };
  final next = <Map<String, Object?>>[];
  var after = now;
  while (next.length < _count) {
    final slot = job.schedule.next(after);
    if (slot == null) break;
    next.add({'utc': slot.toIso8601String(), 'local': _local(slot, zone)});
    after = slot;
  }
  return {
    'schedule': '\${job.schedule}',
    'zone': zone,
    'overlap': job.overlap.name,
    'catchUp': job.catchUp.name,
    'next': next,
  };
}

String _local(DateTime slot, String zone) {
  try {
    final local = tz.TZDateTime.from(slot, zone == 'UTC' ? tz.UTC : tz.getLocation(zone));
    final offset = local.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final minutes = offset.inMinutes.abs();
    String two(int value) => value.toString().padLeft(2, '0');
    return '\${local.year}-\${two(local.month)}-\${two(local.day)} \${two(local.hour)}:\${two(local.minute)} '
        '\$sign\${two(minutes ~/ 60)}:\${two(minutes % 60)}';
  } on Object {
    return slot.toIso8601String();
  }
}
''';

/// Gives the source of the runner of `cadence diff` for the [config].
///
/// The runner builds the app as [runnerSource] tells. Then it compares the contract snapshot of each version with the
/// file `v<version>.snapshot.json` in [folder], with `ContractDiff`. The [folder] is relative to the package of the
/// service. The package of the service must have `cadence_test` as a dependency or as a dev dependency.
///
/// The result has `issues` and `versions`. For each version of the app or of the [folder], the result has these
/// values:
///
/// - `version`;
/// - `state`: `same`, `changed`, `added` or `removed`;
/// - the `breaking` and `nonBreaking` changes.
///
/// A removed version is a breaking change.
String diffRunnerSource(CadenceConfig config, {required String folder}) => runnerSource(
  config,
  imports: const ['package:cadence_test/cadence_test.dart'],
  body: _diffRunnerSourceText.replaceAll('{{folder}}', jsonEncode(folder)),
);

/// The text of [diffRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _diffRunnerSourceText = '''
const _folder = {{folder}};

Map<String, Object?> _run(App<Object?, Object?> app) {
  final before = <String, Object?>{};
  final directory = Directory(_folder);
  if (directory.existsSync()) {
    for (final file in directory.listSync().whereType<File>()) {
      final match = RegExp(r'v([^/\\\\]+)\\.snapshot\\.json\$').firstMatch(file.path);
      if (match != null) before[match[1]!] = jsonDecode(file.readAsStringSync());
    }
  }
  final after = {
    for (final version in app.versions.known)
      '\$version': jsonDecode(contractSnapshot(app.routes, version: version, effects: app.effectRegistry, namespace: app.namespace)),
  };
  return {
    'issues': const <Object?>[],
    'versions': [
      for (final version in {...before.keys, ...after.keys}) _compare(version, before[version], after[version]),
    ],
  };
}

Map<String, Object?> _compare(String version, Object? before, Object? after) {
  if (before == null) return {'version': version, 'state': 'added'};
  if (after == null) {
    return {
      'version': version,
      'state': 'removed',
      'breaking': ['the version \$version was removed'],
    };
  }
  final diff = ContractDiff.of(before, after);
  return {
    'version': version,
    'state': diff.isEmpty ? 'same' : 'changed',
    'breaking': [for (final change in diff.breaking) '\$change'],
    'nonBreaking': [for (final change in diff.nonBreaking) '\$change'],
  };
}
''';
