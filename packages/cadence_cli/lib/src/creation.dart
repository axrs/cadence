part of 'create_command.dart';

/// The steps of one `cadence create`. A step that fails writes why to [err], and gives the exit code.
final class _Creation {
  _Creation(this.options, {required this.out, required this.err, required this.tools});

  /// The options of the command.
  final CreateOptions options;

  /// The normal output.
  final StringSink out;

  /// The output of the errors.
  final StringSink err;

  /// The step that runs `dart`, whether `pub get` is offline, and the runner of `cadence infra export`.
  final ({CreateStep step, bool offline, AppRunner runner}) tools;

  /// Gives the files of the project from the [template], or `null` if the checkout or the template has a problem.
  Future<Map<String, String>?> files(ProjectTemplate template, Map<String, String> overrides) async {
    final paths = _paths(template, overrides);
    if (paths == null) return null;
    final ref = switch (options.cadencePath) {
      final checkout? => await _commitOf(checkout),
      null => null,
    };
    return _valueOr(renderTemplate(template, options.name, overrides: paths, cadenceRef: ref));
  }

  /// Gives the paths of the packages that the project overrides, or `null` if the checkout has a problem.
  Map<String, String>? _paths(ProjectTemplate template, Map<String, String> overrides) {
    var paths = overrides;
    if (options.cadencePath case final checkout?) {
      final found = _valueOr(checkoutPackages(checkout));
      if (found == null) return null;
      paths = {...found, ...overrides};
    }
    if (paths.isEmpty) return paths;
    // Override only the packages that the project uses. An unused package could make `pub get` fail.
    return switch (renderTemplate(template, options.name)) {
      Pass(:final value) => neededPackages(value, paths),
      Fail() => paths,
    };
  }

  /// Gives the value of the [result]. If it is a `Fail`, writes the reason of its first issue, and gives `null`.
  T? _valueOr<T>(Checked<T> result) {
    if (result case Pass(:final value)) return value;
    err.writeln('cadence create: ${_reasonOf(result.issuesOrNull!)}');
    return null;
  }

  /// Writes the [files] to the folder [root]. Gives the exit code if the folder is not empty or a write fails.
  int? write(Directory root, Map<String, String> files) {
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
    return null;
  }

  /// Runs `dart pub get` and `dart format .` in the folder [root]. Gives the exit code of the first that fails.
  Future<int?> runDart(Directory root) async {
    for (final arguments in [
      ['pub', 'get', if (tools.offline) '--offline'],
      ['format', '.'],
    ]) {
      if (await _runOne(root, arguments) case final code?) return code;
    }
    return null;
  }

  /// Runs `dart` with the [arguments] in the folder [root]. Gives the exit code if it does not start or fails.
  Future<int?> _runOne(Directory root, List<String> arguments) async {
    final command = 'dart ${arguments.join(' ')}';
    switch (await tools.step(root.path, arguments)) {
      case Fail(:final issues):
        err.writeln('cadence create: $command did not start. ${_reasonOf(issues)}');
        return exitProblem;
      case Pass(value: (final code, final output)) when code != 0:
        err
          ..writeln('cadence create: $command gave $code.')
          ..writeln(output.trim());
        return exitProblem;
      case Pass():
        out.writeln('Ran `$command`.');
        return null;
    }
  }

  /// Runs `cadence infra export` in the service of the project, if the options ask for it.
  Future<int?> exportInfra(Directory root) async {
    final infra = options.infra;
    if (infra == null) return null;
    final service = Directory('${root.path}${Platform.pathSeparator}${options.name}_service');
    final format = InfraFormat.values.byName(infra);
    final exported = switch (await CadenceConfig.load(directory: service)) {
      Pass(value: final config) => await infraExport(
        config,
        directory: service,
        runner: tools.runner,
        out: out,
        err: err,
        format: format,
      ),
      Fail() => exitConfig,
    };
    if (exported == exitOk) return null;
    err.writeln('cadence create: cadence infra export --format $infra gave $exported.');
    return exitProblem;
  }

  /// Writes the next steps for the new service.
  void showNext() => out
    ..writeln()
    ..writeln('The service ${options.name} is ready. Next:')
    ..writeln('  cd ${options.name}/${options.name}_service')
    ..writeln('  cadence check')
    ..writeln('  dart test')
    ..writeln('  cadence dev');
}

/// Gives the reason of the first of the [issues], as a sentence.
String _reasonOf(Issues issues) {
  final hint = issues.first.hint;
  return _sentence(hint is Because ? hint.reason : issues.first.code);
}

/// Gives the commit of the git checkout at [path], or `null` if git cannot give it.
///
/// The CI workflow of the project checks out cadence at this commit. This function does not throw.
Future<String?> _commitOf(String path) async {
  try {
    final result = await Process.run('git', ['-C', path, 'rev-parse', 'HEAD']);
    final commit = '${result.stdout}'.trim();
    return result.exitCode == 0 && RegExp(r'^[0-9a-f]{40}$').hasMatch(commit) ? commit : null;
  } on Object {
    return null;
  }
}

/// Gives the [text] with a period at the end. If the [text] has a period at the end, gives it with no change.
String _sentence(String text) => text.endsWith('.') ? text : '$text.';
