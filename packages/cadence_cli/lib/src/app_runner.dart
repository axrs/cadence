/// The runner of the app: a Dart file that the command writes and runs in the package of the service.
library;

import 'dart:convert';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'cadence_config.dart';

/// Runs a generated Dart file in the package of a service, and gives the JSON result of the file.
abstract interface class AppRunner {
  /// Writes the [source] as the runner [name] in [directory], runs it, and gives the JSON object that it wrote.
  ///
  /// If the runner gives no result, for example because it does not compile, gives `Fail` with `Unavailable`. The
  /// hint has the output of the runner. This method does not throw.
  Future<Checked<Map<String, Object?>>> run(String name, String source, Directory directory);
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
      final process = await Process.run(
        _dart(),
        ['run', script.path, result.path],
        workingDirectory: service.path,
        runInShell: Platform.isWindows,
      );
      if (!await result.exists()) {
        final output = '${process.stdout}${process.stderr}'.trim();
        return _failed('the runner stopped with the exit code ${process.exitCode} and gave no result:\n$output');
      }
      final decoded = jsonDecode(await result.readAsString());
      if (decoded is Map<String, Object?>) return Pass(decoded);
      return _failed('the result of the runner is not a JSON object');
    } on Object catch (error) {
      return _failed('the runner did not run: $error');
    }
  }

  /// Gives the `dart` executable. If the command runs on the Dart VM, it is the same executable.
  static String _dart() {
    final executable = Platform.resolvedExecutable;
    final name = executable.split(RegExp(r'[/\\]')).last.toLowerCase();
    return name == 'dart' || name == 'dart.exe' ? executable : 'dart';
  }

  static Checked<Map<String, Object?>> _failed(String reason) =>
      Fail(Issues.of(Issue(const Unavailable(), hint: Because(reason))));
}

/// Gives the source of the runner of `cadence check` for the [config].
///
/// The runner calls the tooling root, and builds the app with an authenticator that makes each caller anonymous.
/// Thus a route that requires authentication builds with no provider. Then the runner compares the contract
/// snapshot of each version with its file in `test/contracts`. The package of the service must have
/// `cadence_test` as a dependency or as a dev dependency.
///
/// The runner writes a JSON object to the file of its first argument:
///
/// - `issues`: the issues of the root and of `App.build`. Each issue has `code`, `pointer` and `reason`.
/// - `warnings`: the warnings of the app, in the same form.
/// - `snapshots`: for each version, `version`, `file`, `state` (`current`, `missing` or `changed`), and the
///   `breaking` and `nonBreaking` changes.
/// - `error`: a text, if a function of the configuration did not agree with its contract or threw.
String checkRunnerSource(CadenceConfig config) =>
    '''
// The `cadence` command wrote this file. Do not change it. The command writes it again for each run.
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import '${config.app.library}' as app_library;
import '${config.tooling.library}' as root_library;

Future<void> main(List<String> arguments) async {
  Map<String, Object?> result;
  try {
    result = await _check();
  } on Object catch (error) {
    result = {'error': '\$error'};
  }
  await File(arguments.single).writeAsString(jsonEncode(result));
  exit(0);
}

Future<Map<String, Object?>> _check() async {
  final Object? made = await root_library.${config.tooling.name}();
  var root = made;
  if (made is Checked<Object?>) {
    switch (made) {
      case Fail(:final issues):
        return {'issues': _issues(issues)};
      case Pass(:final value):
        root = value;
    }
  }
  final Function build = app_library.${config.app.name};
  final Object? built = await Function.apply(build, [root], {#auth: const _Anonymous()});
  switch (built) {
    case Fail(:final issues):
      return {'issues': _issues(issues)};
    case Pass(value: final App<Object?, Object?> app):
      return {
        'issues': const <Object?>[],
        'warnings': _issues(app.warnings),
        'snapshots': [for (final version in app.versions.known) _snapshot(app, version)],
      };
    default:
      return {'error': '${config.app} gave \${built.runtimeType}, not a Checked<App>'};
  }
}

List<Object?> _issues(Iterable<Issue> issues) => [
  for (final issue in issues)
    {
      'code': issue.code,
      'pointer': issue.at.pointer,
      if (issue.hint case Because(:final reason)) 'reason': reason,
    },
];

Map<String, Object?> _snapshot(App<Object?, Object?> app, ApiVersion version) {
  final path = 'test/contracts/v\$version.snapshot.json';
  final found = {'version': '\$version', 'file': path};
  final file = File(path);
  if (!file.existsSync()) return {...found, 'state': 'missing'};
  final text = contractSnapshot(app.routes, version: version, effects: app.effects);
  final kept = file.readAsStringSync().replaceAll('\\r\\n', '\\n');
  if (kept == text) return {...found, 'state': 'current'};
  final diff = ContractDiff.of(jsonDecode(kept), jsonDecode(text));
  return {
    ...found,
    'state': 'changed',
    'breaking': [for (final change in diff.breaking) '\$change'],
    'nonBreaking': [for (final change in diff.nonBreaking) '\$change'],
  };
}

final class _Anonymous implements Authenticator<Never> {
  const _Anonymous();

  @override
  Future<AuthOutcome> authenticate(RawRequest request, Never dependencies) async => const Anonymous();
}
''';
