/// The command `cadence create`: a new service from a project template.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'exit_codes.dart';
import 'templates/project_template.dart';
import 'templates/shelf_template.g.dart';

/// Runs a step of `cadence create`: `dart` with the [arguments] in the [directory]. Gives the exit code and the
/// output.
///
/// The step does not throw. If `dart` does not start, the result is a `Fail` with `Unavailable`.
typedef CreateStep = Future<Checked<(int, String)>> Function(List<String> arguments, String directory);

/// A [CreateStep] that runs the `dart` command of the `PATH`.
Future<Checked<(int, String)>> dartStep(List<String> arguments, String directory) async {
  try {
    final result = await Process.run('dart', arguments, workingDirectory: directory, runInShell: Platform.isWindows);
    return Pass((result.exitCode, '${result.stdout}${result.stderr}'));
  } on Object catch (error) {
    return Fail(Issues.of(Issue(const Unavailable(), hint: Because('$error'))));
  }
}

/// The options of `cadence create`.
final class CreateOptions {
  /// Makes the options.
  const CreateOptions({required this.name, this.runtime = 'shelf'});

  /// Reads the options from [arguments]: `<name> [--runtime shelf]`. Gives `null` if they are not correct.
  static CreateOptions? parse(List<String> arguments) {
    String? name;
    String? runtime;
    for (var i = 0; i < arguments.length; i++) {
      final argument = arguments[i];
      if (argument == '--runtime' && runtime == null && i + 1 < arguments.length) {
        runtime = arguments[++i];
      } else if (argument.startsWith('--runtime=') && runtime == null) {
        runtime = argument.substring('--runtime='.length);
      } else if (!argument.startsWith('-') && name == null) {
        name = argument;
      } else {
        return null;
      }
    }
    if (name == null || runtime == '') return null;
    return CreateOptions(name: name, runtime: runtime ?? 'shelf');
  }

  /// The name of the service in snake case, for example `my_notes`. It is also the name of the folder.
  final String name;

  /// The runtime of the template, for example `shelf`.
  final String runtime;
}

/// The templates of `cadence create`, by their runtime.
const _templates = {'shelf': shelfTemplate};

/// Runs `cadence create`, and gives the exit code.
///
/// The command writes the template of the runtime to a new folder with the name of the service in [directory]. Then
/// it runs `dart pub get` and `dart format .` in the folder with [step]. The files are the team's files: no command
/// writes them again.
///
/// The exit code is:
///
/// - [exitOk] if the project is ready.
/// - [exitUsage] if the name is not snake case, or the runtime has no template.
/// - [exitProblem] if the folder is not empty, a file cannot be written, or a step fails.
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
}) async {
  final template = _templates[options.runtime];
  if (template == null) {
    err.writeln(
      'cadence create: no template for the runtime ${options.runtime}. The runtimes are: ${_templates.keys.join(', ')}.',
    );
    return exitUsage;
  }
  final Map<String, String> files;
  switch (renderTemplate(template, options.name, overrides: overrides)) {
    case Fail(:final issues):
      final hint = issues.first.hint;
      err.writeln('cadence create: ${hint is Because ? hint.reason : issues.first.code}.');
      return exitUsage;
    case Pass(:final value):
      files = value;
  }
  final root = Directory('${directory.path}${Platform.pathSeparator}${options.name}');
  try {
    if (root.existsSync() && root.listSync().isNotEmpty) {
      err.writeln('cadence create: the folder ${root.path} is not empty.');
      return exitProblem;
    }
    for (final MapEntry(key: path, value: text) in files.entries) {
      File('${root.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    }
  } on Object catch (error) {
    err.writeln('cadence create: the files cannot be written: $error');
    return exitProblem;
  }
  out.writeln('Wrote ${files.length} files to ${root.path}.');
  for (final arguments in [
    ['pub', 'get', if (offline) '--offline'],
    ['format', '.'],
  ]) {
    final command = 'dart ${arguments.join(' ')}';
    switch (await step(arguments, root.path)) {
      case Fail(:final issues):
        final hint = issues.first.hint;
        err.writeln('cadence create: $command did not start: ${hint is Because ? hint.reason : issues.first.code}');
        return exitProblem;
      case Pass(value: (final code, final output)) when code != 0:
        err
          ..writeln('cadence create: $command gave $code.')
          ..writeln(output.trim());
        return exitProblem;
      case Pass():
        out.writeln('Ran $command.');
    }
  }
  out
    ..writeln()
    ..writeln('The service ${options.name} is ready. Next:')
    ..writeln('  cd ${options.name}/${options.name}_service')
    ..writeln('  cadence check')
    ..writeln('  dart test')
    ..writeln('  cadence dev');
  return exitOk;
}
