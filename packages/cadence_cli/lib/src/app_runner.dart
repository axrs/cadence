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

part 'check_runner_source.dart';
part 'query_runner_sources.dart';
part 'dev_runner_text.dart';
part 'dev_runner_source.dart';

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

// The runner does not know the type of the dependencies, so the type is Never. A call to authenticate fails, because
// no value has the type Never. This runner only builds the app, and sends no request to it.
// Do not copy this class into a runner that serves requests.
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

/// Gives the import line of the [library]: a URI, with a prefix after ` as ` if there is one.
String _import(String library) {
  final [uri, ...prefix] = library.split(' as ');
  return "import '$uri'${prefix.isEmpty ? '' : ' as ${prefix.single}'};\n";
}
