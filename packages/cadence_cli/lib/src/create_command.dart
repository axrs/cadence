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
  static CreateOptions? parse(List<String> arguments) {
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

/// Gives the path of each package in `packages/` of the cadence checkout in [folder], by the name of the package.
///
/// If the folder has no `packages/cadence/pubspec.yaml`, gives a `Fail` with `NotFound` at `/cadence-path`. The
/// paths are absolute, with `/`. This function does not throw.
Checked<Map<String, String>> checkoutPackages(String folder) {
  final at = IssuePath.root / 'cadence-path';
  try {
    final packages = Directory('${Directory(folder).absolute.path}${Platform.pathSeparator}packages');
    if (!File('${packages.path}/cadence/pubspec.yaml').existsSync()) return _notCheckout(at, folder);
    return Pass(_packagesIn(packages));
  } on Object catch (error) {
    return Fail(
      Issues.of(
        Issue(const Unavailable(), at: at, hint: Because('The packages of the checkout cannot be read ($error).')),
      ),
    );
  }
}

/// Gives a `Fail` with `NotFound` at [at]: the [folder] is not a checkout of cadence.
Checked<Map<String, String>> _notCheckout(IssuePath at, String folder) => Fail(
  Issues.of(
    Issue(
      const NotFound('checkout'),
      at: at,
      hint: Because('The folder $folder is not a checkout of cadence. It has no packages/cadence/pubspec.yaml.'),
    ),
  ),
);

/// Gives the absolute path of each package in the folder [packages], with `/`, by the name of the package.
Map<String, String> _packagesIn(Directory packages) => {
  for (final entry in packages.listSync()..sort((a, b) => a.path.compareTo(b.path)))
    ?_packageName(entry): entry.absolute.path.replaceAll(r'\', '/'),
};

/// Gives the name in the `pubspec.yaml` of the folder [entry], or `null` if the entry is not a package.
String? _packageName(FileSystemEntity entry) {
  if (entry is! Directory) return null;
  final pubspec = File('${entry.path}/pubspec.yaml');
  if (!pubspec.existsSync()) return null;
  return RegExp(r'^name:\s*(\S+)', multiLine: true).firstMatch(pubspec.readAsStringSync())?[1];
}

/// Gives the packages of [paths] that the project of the [files] needs, with their paths.
///
/// The project needs these packages:
///
/// - each package that a `pubspec.yaml` of the [files] names in `dependencies` or `dev_dependencies`;
/// - `cadence_lints`, if `analysis_options.yaml` names it;
/// - each package of [addablePackages];
/// - each package that the `dependencies` of a needed package name. The function reads them from the
///   `pubspec.yaml` at the path of the package.
///
/// Thus the project gets no
/// override for a package that it does not use. An override takes part in the resolution, so an unused package
/// could make `pub get` fail. If a `pubspec.yaml` of a path cannot be read, the function keeps the package and does
/// not follow its dependencies. This function does not throw.
Map<String, String> neededPackages(Map<String, String> files, Map<String, String> paths) {
  final needed = _withDependencies(paths, _directNeeds(paths, files));
  return {
    for (final MapEntry(:key, :value) in paths.entries)
      if (needed.contains(key)) key: value,
  };
}

/// Gives the packages of [paths] that the [files] name, and each package of [addablePackages].
Set<String> _directNeeds(Map<String, String> paths, Map<String, String> files) => {
  ...addablePackages.where(paths.containsKey),
  for (final MapEntry(key: path, value: text) in files.entries) ...[
    if (path.endsWith('pubspec.yaml')) ..._named(text, paths.keys.toSet(), const {'dependencies', 'dev_dependencies'}),
    if (path.endsWith('analysis_options.yaml') && text.contains('cadence_lints') && paths.containsKey('cadence_lints'))
      'cadence_lints',
  ],
};

/// Gives the [direct] packages, and each package that the `dependencies` of a needed package name.
Set<String> _withDependencies(Map<String, String> paths, Set<String> direct) {
  final needed = {...direct};
  final queue = [...needed];
  while (queue.isNotEmpty) {
    final text = _pubspecAt(paths[queue.removeLast()]);
    if (text == null) continue;
    for (final dependency in _named(text, paths.keys.toSet(), const {'dependencies'})) {
      if (needed.add(dependency)) queue.add(dependency);
    }
  }
  return needed;
}

/// Gives the text of the `pubspec.yaml` in the folder [path], or `null` if it cannot be read.
String? _pubspecAt(String? path) {
  if (path == null) return null;
  try {
    return File('$path/pubspec.yaml').readAsStringSync();
  } on Object {
    return null;
  }
}

/// The packages that a command of `cadence add` tells you to add, for example `cadence_webhooks` for a webhook.
///
/// A project of a checkout gets an override for each of them. Thus `dart pub add` finds the package of the checkout.
const addablePackages = {'cadence_webhooks'};

/// Gives each package of [known] that a section of [sections] of the [pubspec] names.
Set<String> _named(String pubspec, Set<String> known, Set<String> sections) {
  final names = <String>{};
  String? section;
  for (final line in pubspec.split('\n')) {
    if (line.trim().isEmpty || line.trimLeft().startsWith('#')) continue;
    if (!line.startsWith(' ')) {
      final colon = line.indexOf(':');
      section = (colon < 0 ? line : line.substring(0, colon)).trim();
      continue;
    }
    if (!sections.contains(section)) continue;
    final match = RegExp(r'^  ([a-z_][a-z0-9_]*):').firstMatch(line);
    if (match != null && known.contains(match[1])) names.add(match[1]!);
  }
  return names;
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
