/// The runner of the app: a Dart file that the command writes and runs in the package of the service.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'cadence_config.dart';
import 'dart_program.dart';
import 'dev_server.dart';
import 'explorer_assets.dart';
import 'local_issuer_seed.dart';
import 'recorded_namespace.dart';

/// Runs a generated Dart file in the package of a service, and gives the JSON result of the file.
abstract interface class AppRunner {
  /// Writes the [source] as the runner [name] in [directory], runs it, and gives the JSON object that it wrote.
  ///
  /// If the runner gives no result, for example because it does not compile, gives `Fail` with `Unavailable`. The
  /// hint has the output of the runner. This method does not throw.
  Future<Checked<Map<String, Object?>>> run(String name, String source, Directory directory);

  /// Writes the [source] as the runner [name] in [directory], and runs it until it stops.
  ///
  /// When a Dart file of the service changes, the runner reloads (see `DevServer`). The output of the runner goes to
  /// the standard output and the standard error of this process. Gives the exit code of the runner. If the runner
  /// does not start, writes the reason to the standard error, and gives 1. This method does not throw.
  ///
  /// The runner gets the variables of this process and the [environment]. When [stop] completes, the runner stops,
  /// and the method gives 0.
  Future<int> serve(
    Directory directory,
    String name,
    String source, {
    Map<String, String> environment = const {},
    Future<void>? stop,
  });
}

/// An [AppRunner] that runs the file with `dart run` in the directory of the service.
///
/// The file is `.dart_tool/cadence/<name>.dart`. The runner writes its result to `.dart_tool/cadence/<name>.json`.
final class DartAppRunner implements AppRunner {
  /// Makes the runner.
  const DartAppRunner();

  @override
  Future<Checked<Map<String, Object?>>> run(String name, String source, Directory directory) async {
    final service = directory.absolute;
    final folder = Directory('${service.path}/.dart_tool/cadence');
    final script = File('${folder.path}/$name.dart');
    final result = File('${folder.path}/$name.json');
    try {
      await folder.create(recursive: true);
      await script.writeAsString(source);
      if (await result.exists()) await result.delete();
      final arguments = ['run', script.path, result.path];
      return switch (_dartFor(arguments)) {
        Fail(:final issues) => Fail(issues),
        Pass(value: final dart) => await _runWith(dart, arguments, service: service, result: result),
      };
    } on Object catch (error) {
      return _failed('the runner did not run: $error');
    }
  }

  /// Gives the Dart program, if it accepts the [arguments].
  static Checked<DartProgram> _dartFor(List<String> arguments) => switch (findDart()) {
    Pass(value: final dart) => switch (dart.check(arguments)) {
      Fail(:final issues) => Fail(issues),
      Pass() => Pass(dart),
    },
    Fail(:final issues) => Fail(issues),
  };

  /// Runs the [dart] program with the [arguments] in the [service], and gives the JSON object in the file [result].
  static Future<Checked<Map<String, Object?>>> _runWith(
    DartProgram dart,
    List<String> arguments, {
    required Directory service,
    required File result,
  }) async {
    final process = await Process.run(dart.path, arguments, workingDirectory: service.path, runInShell: dart.shell);
    if (!await result.exists()) {
      final output = '${process.stdout}${process.stderr}'.trim();
      return _failed('the runner stopped with the exit code ${process.exitCode} and gave no result:\n$output');
    }
    return _resultOf(service, jsonDecode(await result.readAsString()));
  }

  /// Gives the [decoded] result of a runner, if it is a JSON object, and records the namespace of the [service].
  static Future<Checked<Map<String, Object?>>> _resultOf(Directory service, Object? decoded) async {
    if (decoded is! Map<String, Object?>) return _failed('the result of the runner is not a JSON object');
    if (decoded['namespace'] case final String namespace) await recordNamespace(service, namespace);
    return Pass(decoded);
  }

  @override
  Future<int> serve(
    Directory directory,
    String name,
    String source, {
    Map<String, String> environment = const {},
    Future<void>? stop,
  }) async {
    final service = directory.absolute;
    final script = File('${service.path}/.dart_tool/cadence/$name.dart');
    if (!await _writeScript(script, source)) return 1;
    switch (_dartFor(DevServer.argumentsOf(script))) {
      case Fail(:final issues):
        stderr.writeln('The runner did not start. ${_reasonOf(issues)}');
        return 1;
      case Pass(value: final dart):
        final server = DevServer(script, service, dart: dart.path, shell: dart.shell, environment: environment);
        unawaited(stop?.then((_) => server.stop()));
        return server.run();
    }
  }

  /// Writes the [source] to the [script], and gives whether the write passed. If it failed, writes the reason.
  static Future<bool> _writeScript(File script, String source) async {
    try {
      await script.parent.create(recursive: true);
      await script.writeAsString(source);
      return true;
    } on Object catch (error) {
      stderr.writeln('The runner was not written: $error');
      return false;
    }
  }

  /// The reasons of the [issues], for people.
  static String _reasonOf(Issues issues) => [
    for (final issue in issues)
      if (issue.hint case Because(:final reason)) reason,
  ].join(' ');

  static Checked<Map<String, Object?>> _failed(String reason) =>
      Fail(Issues.of(Issue(const Unavailable(), hint: Because(reason))));
}

/// Gives the source of the runner of `cadence check` for the [config].
///
/// The runner builds the app as [runnerSource] tells. Then it compares the contract snapshot of each version with its
/// file in `test/contracts`. The package of the service must have `cadence_test` as a dependency or as a dev
/// dependency.
///
/// The result has `issues`, `namespace`, `warnings`, `snapshots` and `documented`. The `namespace` is the namespace
/// of `App.build`, and each snapshot has the codes in it. For each version, a snapshot has `version`,
/// `file`, `state` (`current`, `missing` or `changed`), and the `breaking` and `nonBreaking` changes. The
/// `documented` map has the codes of the `documentedIssues` of each endpoint, by the name of the endpoint. The
/// `declared` map has the domain kinds of `issues` less the implied kinds, with the class name of each kind by its
/// code. The `untested` map has the reason of each kind in `untested`, by its code.
///
/// If [samples] is `true`, the result has `samples`. For each endpoint, it has the problems of its sample request.
/// For each contract of a response, it has the problems of `rulesAgreeProblems`.
String checkRunnerSource(CadenceConfig config, {bool samples = false}) => runnerSource(
  config,
  imports: const ['package:cadence_test/cadence_test.dart'],
  body: 'const _withSamples = $samples;\n\n$_checkRunnerSourceText',
);

/// The text of [checkRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _checkRunnerSourceText = r'''
Map<String, Object?> _run(App<Object?, Object?> app) => {
  'issues': const <Object?>[],
  'namespace': app.namespace,
  'warnings': _issues(app.warnings),
  'snapshots': [for (final version in app.versions.known) _snapshot(app, version)],
  'documented': {
    for (final route in app.routes)
      route.endpoint.name: [
        for (final infos in route.endpoint.documentedIssues.values)
          for (final info in infos) info.code,
      ],
  },
  'declared': {
    for (final route in app.routes)
      route.endpoint.name: {
        for (final info in route.endpoint.issues.difference(route.endpoint.impliedIssues))
          info.code: _kindName(info),
      },
  },
  'untested': {
    for (final route in app.routes)
      route.endpoint.name: {
        for (final MapEntry(:key, :value) in route.endpoint.untested.entries) key.code: value,
      },
  },
  if (_withSamples) 'samples': _samples(app),
};

List<Object?> _samples(App<Object?, Object?> app) {
  final seen = <String>{};
  return [
    for (final route in app.routes) ...[
      {
        'name': 'the request of ${route.endpoint.name}',
        'problems': switch (sampleRequest(route.endpoint)) {
          Fail(:final issues) => [
            for (final issue in issues) 'no sample at "${issue.at.pointer}": ${issue.kind.params['reason'] ?? issue.code}',
          ],
          Pass() => const <String>[],
        },
      },
      for (final spec in route.endpoint.responses.values)
        for (final contract in [?spec.contract, for (final (_, contract) in spec.versions) contract])
          if (seen.add(contract.name)) {'name': contract.name, 'problems': _agree(contract)},
    ],
  ];
}

List<String> _agree(Contract<Object?> contract) {
  try {
    return rulesAgreeProblems(contract);
  } on Object catch (error) {
    return ['the check stopped: $error'];
  }
}

String _kindName(IssueInfo<IssueKind> info) {
  final type = '${info.runtimeType}';
  final start = type.indexOf('<');
  return start < 0 ? type : type.substring(start + 1, type.length - 1);
}

Map<String, Object?> _snapshot(App<Object?, Object?> app, ApiVersion version) {
  final path = 'test/contracts/v$version.snapshot.json';
  final found = {'version': '$version', 'file': path};
  final file = File(path);
  if (!file.existsSync()) return {...found, 'state': 'missing'};
  final text = contractSnapshot(app.routes, version: version, effects: app.effectRegistry, namespace: app.namespace);
  final kept = file.readAsStringSync().replaceAll('\r\n', '\n');
  if (kept == text) return {...found, 'state': 'current'};
  final diff = ContractDiff.of(jsonDecode(kept), jsonDecode(text));
  return {
    ...found,
    'state': 'changed',
    'breaking': [for (final change in diff.breaking) '$change'],
    'nonBreaking': [for (final change in diff.nonBreaking) '$change'],
  };
}
''';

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

/// Gives the source of a runner for the [config]: the code that builds the app, and the [body] of the command.
///
/// The runner calls the tooling root. The root can be a value, a `Checked`, or a `Future` of one of them. Then the
/// runner builds the app with an authenticator that makes each caller anonymous. Thus a route that requires
/// authentication builds with no provider. The [body] must declare
/// `Map<String, Object?> _run(App<Object?, Object?> app)`, or a `_run` that gives a `Future` of the map. The [body]
/// can import the libraries of [imports]. An entry of
/// [imports] is the URI of a library. It can have a prefix after ` as `, for example `package:a/a.dart as a`.
///
/// The runner writes a JSON object to the file of its first argument. If the root or the build fails, the object has
/// the `issues`. Each issue has `code`, `pointer` and `reason`. If a function of the configuration does not agree
/// with its contract or throws, the object has the text `error`. Else the object is the result of `_run`.
String runnerSource(CadenceConfig config, {required String body, List<String> imports = const []}) => _runnerSourceText
    .replaceAll('{{imports}}', [for (final library in imports) _import(library)].join())
    .replaceAll('{{appLibrary}}', '${config.app.library}')
    .replaceAll('{{toolingLibrary}}', '${config.tooling.library}')
    .replaceAll('{{toolingName}}', config.tooling.name)
    .replaceAll('{{appName}}', config.app.name)
    .replaceAll('{{app}}', '${config.app}')
    .replaceAll('{{body}}', body);

/// The text of [runnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _runnerSourceText = '''
// The `cadence` command wrote this file. Do not change it. The command writes it again for each run.
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
{{imports}}import '{{appLibrary}}' as app_library;
import '{{toolingLibrary}}' as root_library;

Future<void> main(List<String> arguments) async {
  Map<String, Object?> result;
  try {
    final built = await _build();
    result = built is App<Object?, Object?> ? await _run(built) : built as Map<String, Object?>;
  } on Object catch (error) {
    result = {'error': '\$error'};
  }
  await File(arguments.single).writeAsString(jsonEncode(result));
  exit(0);
}

Future<Object> _build() async {
  final Object? made = await root_library.{{toolingName}}();
  var root = made;
  if (made is Checked<Object?>) {
    switch (made) {
      case Fail(:final issues):
        return {'issues': _issues(issues)};
      case Pass(:final value):
        root = value;
    }
  }
  final Function build = app_library.{{appName}};
  final Object? built = await Function.apply(build, [root], {#auth: const _Anonymous()});
  return switch (built) {
    Fail(:final issues) => {'issues': _issues(issues)},
    Pass(value: final App<Object?, Object?> app) => app,
    _ => {'error': '{{app}} gave \${built.runtimeType}, not a Checked<App>'},
  };
}

List<Object?> _issues(Iterable<Issue> issues) => [
  for (final issue in issues)
    {
      'code': issue.code,
      'pointer': issue.at.pointer,
      if (issue.hint case Because(:final reason)) 'reason': reason,
    },
];

final class _Anonymous implements Authenticator<Never> {
  const _Anonymous();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Never deps) async => const Anonymous();
}

{{body}}''';

/// The name of the service extension that builds the app again in the runner of `cadence dev`.
///
/// The extension gives the JSON object `{"built": true}` if the new app serves the next requests. Else the runner
/// writes each issue to the standard error, and the extension gives `{"built": false}`. Then the old app continues
/// to serve the requests.
const rebuildExtension = 'ext.cadence.rebuild';

/// Gives the [text] as a Dart string literal, with each special character escaped.
String _dartString(String text) => jsonEncode(text).replaceAll(r'$', r'\$');

/// The function of `auth.local`, and the file that holds the seed of the local issuer.
typedef DevLocalAuth = ({FunctionRef authenticator, File seedFile});

/// Gives the source of the runner of `cadence dev` for the [config] and its [devRoot].
///
/// The runner calls the dev root, and builds the app with these arguments:
///
/// - `auth`: the authenticator of `auth.dev`, from the dev root. If the configuration has no `auth.dev`, an
///   authenticator that makes each caller anonymous.
/// - `security`: `SecurityPolicy.relaxed(environment: Environment.local)`.
///
/// Then the runner writes the route listing, and serves the app on `127.0.0.1`, also for `localhost`. The port is
/// the environment variable `PORT`, or 8080. If the app has jobs, the runner also runs them with `JobWorkers`. The
/// service extension [rebuildExtension] builds the app again after a hot reload. Then the new app serves the next requests, and new
/// workers run its jobs. The package of the service must have `cadence_shelf` as a dependency or as a dev dependency.
///
/// If [clockSpeed] is not `null`, the runner makes a clock where [clockSpeed] seconds pass in each second. The
/// runner calls the dev root as `devRoot(clock: clock)`, and the workers use the same clock. If the dev root has no
/// `clock` parameter, the app does not build.
///
/// If [localAuth] is not `null`, the runner reads the seed from its file when it starts, and makes the
/// `LocalIssuer` with it. The source of the runner does not hold the seed. The runner gives the dev root and
/// the issuer to the function of `auth.local`, and uses the result in place of the authenticator of `auth.dev`. The
/// package of the service must then have `cadence_auth`.
///
/// If the app does not build at the start, the runner writes each issue, and stops with 78. If the port does not
/// open, the runner stops with 1.
String devRunnerSource(CadenceConfig config, {required FunctionRef devRoot, num? clockSpeed, DevLocalAuth? localAuth}) {
  return _filled(_devRunnerText, {
    ..._devAppValues(config, devRoot, localAuth?.authenticator),
    ..._devIssuerValues(localAuth),
    ..._devClockValues(devRoot, clockSpeed),
    ..._explorerValues(),
  });
}

/// Gives the [text] with the value of each placeholder `{{name}}` of the [values], in the sequence of the values.
String _filled(String text, Map<String, String> values) =>
    values.entries.fold(text, (filled, entry) => filled.replaceAll('{{${entry.key}}}', entry.value));

/// Gives the values of the libraries, the names and the authenticator of the dev runner.
///
/// The [local] function of `auth.local` takes the place of the function of `auth.dev`.
Map<String, String> _devAppValues(CadenceConfig config, FunctionRef dev, FunctionRef? local) {
  final auth = local ?? config.devAuth;
  return {
    'appLibrary': '${config.app.library}',
    'devLibrary': '${dev.library}',
    'authKitImport': local == null ? '' : "import 'package:cadence_auth/cadence_auth.dart' as cadence_auth;\n",
    'authImport': auth == null ? '' : "import '${auth.library}' as auth_library;\n",
    'appName': config.app.name,
    'authArgument': switch ((local, auth)) {
      (final local?, _) => ', auth: (root) => auth_library.${local.name}(root, _issuer)',
      (null, final auth?) => ', auth: auth_library.${auth.name}',
      (null, null) => '',
    },
    'rebuildExtension': rebuildExtension,
    'namespaceRecordPath': namespaceRecordPath,
    'dev': '$dev',
    'app': '${config.app}',
  };
}

/// Gives the values of the local issuer of the dev runner. With no [local] authentication, the runner has no issuer.
Map<String, String> _devIssuerValues(DevLocalAuth? local) => {
  'issuer': local == null
      ? ''
      : _filled(_devIssuerText, {
          'localIssuerUrl': localIssuerUrl,
          'localAudience': localAudience,
          'path': _dartString(local.seedFile.absolute.path),
        }),
  'issuerLine': local == null
      ? ''
      : "\n  stdout.writeln('Local issuer: $localIssuerUrl, audience $localAudience. "
            "Run cadence token --sub <id> for a token.');",
};

/// Gives the values of the clock of the dev runner. With a [clockSpeed], the clock is faster than the system clock.
Map<String, String> _devClockValues(FunctionRef dev, num? clockSpeed) => clockSpeed == null
    ? {
        'clockSpeed': 'const Clock _clock = Clock.system();',
        'clockLine': '',
        'maxSleepLine': '',
        'makeRoot': 'root_library.${dev.name}()',
        'speedClock': '',
      }
    : {
        'clockSpeed': 'final Clock _clock = _SpeedClock($clockSpeed);',
        'clockLine':
            "\n  stdout.writeln('Clock: $clockSpeed seconds pass in each second, from \${_clock.now().toIso8601String()}.');",
        // The scheduler waits for one minute of the clock at most.
        'maxSleepLine': '\n    maxSleep: Duration(microseconds: (60000000 / $clockSpeed).round()),',
        'makeRoot': 'Function.apply(root_library.${dev.name}, const [], {#clock: _clock})',
        'speedClock': _devSpeedClockText,
      };

/// Gives the page, the script and the style of the explorer, in base64.
Map<String, String> _explorerValues() => {
  'explorerHtml': base64Encode(utf8.encode(explorerHtml)),
  'explorerScript': base64Encode(utf8.encode(explorerScript)),
  'explorerStyle': base64Encode(utf8.encode(explorerStyle)),
};

/// The text of [devRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _devIssuerText = '''

final _issuer = cadence_auth.LocalIssuer(issuer: '{{localIssuerUrl}}', audience: '{{localAudience}}', seed: _localSeed());

/// Reads the seed of the local issuer from the file that cadence dev wrote. This source does not hold the seed.
List<int> _localSeed() {
  try {
    final data = jsonDecode(File({{path}}).readAsStringSync());
    if (data case {'seed': final String text}) return base64Url.decode(text);
    stderr.writeln('The file of the local issuer has no seed.');
  } on Object catch (error) {
    stderr.writeln('The runner did not read the key of the local issuer: \$error');
  }
  exit(1);
}
''';

/// The text of [devRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _devSpeedClockText = '''

final class _SpeedClock implements Clock {
  _SpeedClock(this.speed);

  final num speed;
  final DateTime _start = DateTime.now().toUtc();
  final Stopwatch _watch = Stopwatch()..start();

  @override
  DateTime now() => _start.add(Duration(microseconds: (_watch.elapsedMicroseconds * speed).round()));
}
''';

/// The text of [devRunnerSource]. The function puts the value of each placeholder `{{name}}` in it.
const _devRunnerText = '''
// The `cadence` command wrote this file. Do not change it. The command writes it again for each run.
import 'dart:async';
import 'dart:convert';
import 'dart:developer';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shelf/shelf.dart' as shelf;
import '{{appLibrary}}' as app_library;
import '{{devLibrary}}' as root_library;
{{authKitImport}}{{authImport}}
{{clockSpeed}}
{{issuer}}
// The static types of the functions give the type arguments R and D.
Future<void> main() => _serve(app_library.{{appName}}{{authArgument}});

Future<void> _serve<R, D>(
  FutureOr<Checked<App<R, D>>> Function(R root, {required Authenticator<D> auth, required SecurityPolicy security}) build, {
  Authenticator<D> Function(R root)? auth,
}) async {
  final App<R, D> app;
  switch (await _build(build, auth)) {
    case Fail(:final issues):
      _writeIssues(issues);
      exit(78);
    case Pass(:final value):
      app = value;
  }
  _recordNamespace(app.namespace);
  stdout
    ..writeln(app.describe())
    ..writeln();
  if (build is! _BuildWithLogs<R, D>) {
    stdout
      ..writeln('The logs of the app are in its own format. For text logs, give {{appName}} the argument LogPolicy? logs.')
      ..writeln();
  }
  final queue = AfterResponseQueue();
  var handler = _handlerOf(app, queue);
  var workers = _work(app);{{clockLine}}{{issuerLine}}
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  } on Object catch (error) {
    stderr.writeln('The server did not open localhost:\$port: \$error');
    exit(1);
  }
  _port = server.port;
  server.listen((request) => handleHttpRequest((shelfRequest) => handler(shelfRequest), request));
  registerExtension('{{rebuildExtension}}', (method, parameters) async {
    switch (await _build(build, auth)) {
      case Fail(:final issues):
        _writeIssues(issues);
        return ServiceExtensionResponse.result(jsonEncode({'built': false}));
      case Pass(:final value):
        _recordNamespace(value.namespace);
        handler = _handlerOf(value, queue);
        await workers?.stop();
        workers = _work(value);
        return ServiceExtensionResponse.result(jsonEncode({'built': true}));
    }
  });
  stdout
    ..writeln('Listening on http://localhost:\${server.port}')
    ..writeln('Explorer: http://localhost:\${server.port}/_\${app.namespace}');
}

/// Writes the [namespace] of the app to `{{namespaceRecordPath}}`, for `cadence trace` and `cadence explain`.
void _recordNamespace(String namespace) {
  try {
    File('{{namespaceRecordPath}}')
      ..createSync(recursive: true)
      ..writeAsStringSync(namespace);
  } on Object catch (_) {
    // The record is only a help.
  }
}

/// Starts the workers of the jobs of the [app], or gives `null` if the app has no jobs.
JobWorkers<R, D>? _work<R, D>(App<R, D> app) {
  final runner = _activity.observe(JobRunner.of(app, clock: _clock));
  if (app.jobRegistry.jobs.isEmpty) return null;
  final workers = JobWorkers<R, D>(
    runner,{{maxSleepLine}}
    onFail: (where, issues) {
      stderr.writeln('A job \$where failed. Issues: \${issues.length}.');
      for (final issue in issues) {
        stderr.writeln('  - \${issue.describe()}');
      }
    },
  )..start();
  stdout.writeln(
    'Jobs: \${[for (final MapEntry(:key, :value) in workers.queues.entries) '\${key.name} (\$value)'].join(', ')}',
  );
  return workers;
}

Future<Checked<App<R, D>>> _build<R, D>(
  FutureOr<Checked<App<R, D>>> Function(R root, {required Authenticator<D> auth, required SecurityPolicy security}) build,
  Authenticator<D> Function(R root)? auth,
) async {
  try {
    final Object? made = await {{makeRoot}};
    var root = made;
    if (made is Checked<Object?>) {
      switch (made) {
        case Fail(:final issues):
          return Fail(issues);
        case Pass(:final value):
          root = value;
      }
    }
    if (root is! R) {
      stderr.writeln('{{dev}} gave \${root.runtimeType}, not the root of {{app}}.');
      return Fail(Issues.single(Unexpected(root.runtimeType, StackTrace.current)));
    }
    const security = SecurityPolicy.relaxed(environment: Environment.local);
    final authenticator = auth?.call(root) ?? const _Anonymous();
    // The app function can be async, for example to load the messages of the languages.
    if (build is _BuildWithLogs<R, D>) return await build(root, auth: authenticator, security: security, logs: _devLogs);
    return await build(root, auth: authenticator, security: security);
  } on Object catch (error, stackTrace) {
    stderr.writeln('cadence dev could not build the app with {{app}} and {{dev}}: \$error');
    return Fail(Issues.single(Unexpected(error, stackTrace)));
  }
}

/// An app function that also takes the log policy of `cadence dev`. It can be async.
typedef _BuildWithLogs<R, D> =
    FutureOr<Checked<App<R, D>>> Function(
      R root, {
      required Authenticator<D> auth,
      required SecurityPolicy security,
      LogPolicy? logs,
    });

/// The log policy of `cadence dev`: the text format on the standard output, from the level `debug`.
final _devLogs = LogPolicy(outputs: [LogOutputs.stdout(format: LogFormat.text, minLevel: LogLevel.debug)]);

/// The traces of the last requests, for the explorer at `/_<namespace>`.
final _traces = RingBufferTraceStore();

/// What the workers did with the jobs and the outbox, for the explorer.
final _activity = DevActivity(clock: _clock);

/// The port of the server, for the links to the explorer.
var _port = 0;

/// The files of the explorer, with their content types, by their path after `/_<namespace>`. The paths in the files
/// are at `/_cadence`. `_explore` changes them to the namespace of the app.
final _assets = <String, (String, String)>{
  '': ('text/html; charset=utf-8', utf8.decode(base64Decode('{{explorerHtml}}'))),
  '/explorer.js': ('text/javascript; charset=utf-8', utf8.decode(base64Decode('{{explorerScript}}'))),
  '/explorer.css': ('text/css; charset=utf-8', utf8.decode(base64Decode('{{explorerStyle}}'))),
};

/// The paths of the views of the explorer after `/_<namespace>`. Each view is the same page.
const _pages = {'/routes', '/contracts', '/jobs', '/outbox', '/explain'};

/// Gives the shelf handler of the [app], with the explorer at `/_<namespace>`.
///
/// The handler keeps the trace of each request of the app, and writes a link to the trace of each response with a
/// status of 400 or more.
shelf.Handler _handlerOf<R, D>(App<R, D> app, AfterResponseQueue queue) {
  final explorer = _explorerOf(app);
  final base = '_\${app.namespace}';
  return (request) async {
    final path = request.url.path;
    if (path == base || path.startsWith('\$base/')) {
      return _explore(path.substring(base.length), request, explorer, app.namespace);
    }
    final handled = await app.handle(fromShelf(request));
    if (handled.afterResponse case final work?) queue.schedule(work);
    if (StoredTrace.of(handled.trace, redaction: app.observability.redaction) case Pass(:final value)) {
      await _traces.save(value);
    }
    final status = handled.response.status;
    if (status >= 400) {
      final link = 'http://localhost:\$_port/\$base/traces/\${Uri.encodeComponent(handled.trace.requestId)}';
      stdout.writeln('\${request.method} /\$path \$status: \$link');
    }
    return toShelfResponse(handled.response);
  };
}

/// Answers the [path] after `/_<namespace>`: a file of the explorer, or else a route of [explorer].
FutureOr<shelf.Response> _explore(String path, shelf.Request request, shelf.Handler explorer, String namespace) {
  final page = path.endsWith('/') ? path.substring(0, path.length - 1) : path;
  final asset = _assets[page] ?? (_pages.contains(page) || page.startsWith('/traces/') ? _assets[''] : null);
  if (asset == null) return explorer(request);
  final text = namespace == 'cadence' ? asset.\$2 : asset.\$2.replaceAll('/_cadence', '/_\$namespace');
  return shelf.Response.ok(
    text,
    headers: {
      'content-type': asset.\$1,
      'content-security-policy': SecureHeaders.htmlPolicy,
      'cache-control': 'no-store',
    },
  );
}

/// Builds the app of the dev routes of the [app]. If it does not build, each request of the explorer gets 500.
shelf.Handler _explorerOf<R, D>(App<R, D> app) {
  final built = App.build<Object?, Object?>(
    routes: devToolRoutes<Object?>(
      app.routes,
      traces: _traces,
      activity: _activity,
      explain: app.explain,
      redaction: app.observability.redaction,
      namespace: app.namespace,
    ),
    root: null,
    work: const UnitOfWork.none(reason: 'The explorer reads the records of the dev server only.'),
    security: const SecurityPolicy.strict(environment: Environment.local),
    observability: Observability(logs: LogPolicy.json(write: (_) {})),
  );
  switch (built) {
    case Pass(:final value):
      return toShelf(value);
    case Fail(:final issues):
      _writeIssues(issues);
      return (_) => shelf.Response.internalServerError(body: 'The explorer did not build.');
  }
}

void _writeIssues(Issues issues) {
  stderr.writeln('The app did not build. Issues: \${issues.length}.');
  for (final issue in issues) {
    stderr.writeln('  - \${issue.describe()}');
  }
}

final class _Anonymous implements Authenticator<Never> {
  const _Anonymous();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Never deps) async => const Anonymous();
}
{{speedClock}}''';

/// Gives the import line of the [library]: a URI, with a prefix after ` as ` if there is one.
String _import(String library) {
  final [uri, ...prefix] = library.split(' as ');
  return "import '$uri'${prefix.isEmpty ? '' : ' as ${prefix.single}'};\n";
}
