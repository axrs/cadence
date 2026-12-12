/// The command `cadence create`: a new service from a project template.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'dart_program.dart';
import 'exit_codes.dart';
import 'infra_command.dart';
import 'templates/project_template.dart';
import 'templates/shelf_template.g.dart';

part 'creation.dart';
part 'checkout_packages.dart';

/// Runs a step of `cadence create`: `dart` with the [arguments] in the [directory]. Gives the exit code and the
/// output.
///
/// The step does not throw. If `dart` does not start, the result is a `Fail` with `Unavailable`.
typedef CreateStep = Future<Checked<(int, String)>> Function(String directory, List<String> arguments);

/// A [CreateStep] that runs the `dart` program that [findDart] finds.
///
/// The program can run through `cmd.exe`. If an argument then has a character that `cmd.exe` reads as a command, the
/// step does not run, and gives `Fail` with `Unavailable`.
Future<Checked<(int, String)>> dartStep(String directory, List<String> arguments) async {
  final DartProgram dart;
  switch (findDart()) {
    case Fail(:final issues):
      return Fail(issues);
    case Pass(:final value):
      dart = value;
  }
  if (dart.check(arguments) case Fail(:final issues)) return Fail(issues);
  try {
    final result = await Process.run(dart.path, arguments, workingDirectory: directory, runInShell: dart.shell);
    return Pass((result.exitCode, '${result.stdout}${result.stderr}'));
  } on Object catch (error) {
    return Fail(Issues.of(Issue(const Unavailable(), hint: Because('The process did not run ($error).'))));
  }
}

/// The options of `cadence create`.
final class CreateOptions {
  /// Makes the options.
  const CreateOptions({required this.name, this.runtime = 'shelf', this.db, this.infra, this.cadencePath});

  /// Reads the options from [arguments]:
  /// `<name> [--runtime shelf] [--db postgres|sqlite] [--infra cdk|terraform] [--cadence-path <checkout>]`. Gives
  /// `null` if they are not correct. Only the runtime `lambda` takes `--infra`.
  static CreateOptions? tryParse(List<String> arguments) {
    final values = _valuesOf(arguments);
    return values == null ? null : _optionsOf(values);
  }

  /// The options that take a value in the next argument.
  static const _withValue = {'--runtime', '--db', '--infra', '--cadence-path'};

  /// The options that also take a value in the form `--option=value`.
  static const _withEquals = ['--runtime', '--db', '--cadence-path'];

  /// Reads the value of each option, and the name as the value of `name`.
  ///
  /// If an argument is not known, or an option or the name occurs two times, gives `null`.
  static Map<String, String>? _valuesOf(List<String> arguments) {
    final values = <String, String>{};
    var i = 0;
    while (i < arguments.length) {
      final option = _option(arguments[i], arguments.elementAtOrNull(i + 1));
      if (option == null || values.containsKey(option.key)) return null;
      values[option.key] = option.value;
      i += option.takesNext ? 2 : 1;
    }
    return values;
  }

  /// Reads the option of the [argument], with the [next] argument as its value if the option needs it.
  ///
  /// An argument that does not start with `-` is the name. If the argument is not known, gives `null`.
  static ({String key, String value, bool takesNext})? _option(String argument, String? next) {
    if (_withValue.contains(argument) && next != null) return (key: argument, value: next, takesNext: true);
    for (final option in _withEquals) {
      if (argument.startsWith('$option=')) {
        return (key: option, value: argument.substring(option.length + 1), takesNext: false);
      }
    }
    if (argument.startsWith('-')) return null;
    return (key: 'name', value: argument, takesNext: false);
  }

  /// Makes the options from the [values]. Gives `null` if they are not correct.
  ///
  /// An empty value is not correct. Only the runtime `lambda` takes `--infra`, with `cdk` or `terraform`.
  static CreateOptions? _optionsOf(Map<String, String> values) {
    final name = values['name'];
    final runtime = values['--runtime'];
    final infra = values['--infra'];
    if (name == null || runtime == '' || values['--db'] == '' || values['--cadence-path'] == '') return null;
    if (infra != null && (runtime != 'lambda' || !const {'cdk', 'terraform'}.contains(infra))) return null;
    return CreateOptions(
      name: name,
      runtime: runtime ?? 'shelf',
      db: values['--db'],
      infra: infra,
      cadencePath: values['--cadence-path'],
    );
  }

  /// The name of the service in snake case, for example `my_notes`. It is also the name of the folder.
  final String name;

  /// The runtime of the template: `shelf`, `dart_frog`, `lambda` or `server`.
  final String runtime;

  /// The database of the template, `postgres` or `sqlite`, or `null` for stores in memory only.
  final String? db;

  /// The format of the infrastructure that the command writes to `infra/` of the service: `cdk`, `terraform` or
  /// `null` for none.
  final String? infra;

  /// The folder of a checkout of the cadence repository, or `null` for the packages of pub.dev.
  ///
  /// If it is not `null`, the project uses the packages in `packages/` of the checkout.
  final String? cadencePath;
}

/// The lowest version of Dart that cadence and its starters need.
const minimumDart = (3, 11, 0);

/// Gives a problem if the Dart of [version] is older than [minimumDart], or else `null`.
///
/// The [version] has the form of `Platform.version`, for example `3.10.7 (stable) (...)`. If the text does not start
/// with a version, gives `null`.
String? dartTooOld(String version) {
  final match = RegExp(r'^(\d+)\.(\d+)\.(\d+)').firstMatch(version);
  if (match == null) return null;
  final (major, minor, patch) = (int.parse(match[1]!), int.parse(match[2]!), int.parse(match[3]!));
  final (needMajor, needMinor, needPatch) = minimumDart;
  final older =
      major < needMajor || major == needMajor && (minor < needMinor || minor == needMinor && patch < needPatch);
  if (!older) return null;
  return 'cadence needs Dart $needMajor.$needMinor or later; this is $major.$minor.$patch. '
      'Install a newer Dart from https://dart.dev/get-dart';
}

/// The templates of `cadence create`, by their runtime and their database.
const _templates = {
  ('shelf', null): shelfTemplate,
  ('shelf', 'postgres'): shelfPostgresTemplate,
  ('shelf', 'sqlite'): shelfSqliteTemplate,
  ('dart_frog', null): dartFrogTemplate,
  ('lambda', null): lambdaTemplate,
  ('server', null): serverTemplate,
  ('relic', null): relicTemplate,
};

/// Runs `cadence create`, and gives the exit code.
///
/// The command writes the template of the runtime to a new folder with the name of the service in [directory]. Then
/// it runs `dart pub get` and `dart format .` in the folder with [step]. The files are the team's files: no command
/// writes them again. If the options have `infra`, the command then runs `cadence infra export` in the service with
/// [runner]. It writes the export and its template to `infra/` of the service.
///
/// The exit code is:
///
/// - [exitOk] if the project is ready.
/// - [exitUsage] if the name is not snake case, or the runtime has no template.
/// - [exitProblem] if the folder is not empty, a file cannot be written, or a step fails.
///
/// If the options have `cadencePath`, the workspace gets a path for each package of the checkout that the project
/// uses. If the checkout has no packages, the exit code is [exitUsage]. If the Dart that runs the command is
/// older than [minimumDart], the exit code is [exitProblem]. A test gives [dartVersion] in place of
/// `Platform.version`.
///
/// If you give [overrides], the workspace gets a path for each package. Give [offline] to run `pub get` with
/// `--offline`. A test uses both, because the cadence packages are not on pub.dev. This method does not throw.
Future<int> create(
  CreateOptions options, {
  required Directory directory,
  required StringSink out,
  required StringSink err,
  CreateStep step = dartStep,
  Map<String, String> overrides = const {},
  bool offline = false,
  AppRunner runner = const DartAppRunner(),
  String? dartVersion,
}) async {
  if (dartTooOld(dartVersion ?? Platform.version) case final problem?) {
    err.writeln('cadence create: $problem.');
    return exitProblem;
  }
  final template = _templates[(options.runtime, options.db)];
  if (template == null) return _noTemplate(err, options);
  final creation = _Creation(options, out: out, err: err, tools: (step: step, offline: offline, runner: runner));
  final files = await creation.files(template, overrides);
  if (files == null) return exitUsage;
  final root = Directory('${directory.path}${Platform.pathSeparator}${options.name}');
  if (creation.write(root, files) case final code?) return code;
  if (await creation.runDart(root) case final code?) return code;
  if (await creation.exportInfra(root) case final code?) return code;
  creation.showNext();
  return exitOk;
}

/// Writes that no template agrees with the runtime and the database of the [options], and gives the exit code.
int _noTemplate(StringSink err, CreateOptions options) {
  final known = [for (final (runtime, db) in _templates.keys) db == null ? runtime : '$runtime with --db $db'];
  err.writeln(
    'cadence create: no template for the runtime ${options.runtime}${options.db == null ? '' : ' with --db '
              '${options.db}'}. The templates are: ${known.join(', ')}.',
  );
  return exitUsage;
}
