/// The command `cadence build lambda`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:path/path.dart' as p;

import 'dart_program.dart';
import 'exit_codes.dart';
import 'lambda_zip.dart';

/// The options of `cadence build lambda [--arch arm64|x64] [--out <file>]`.
final class BuildLambdaOptions {
  /// Makes the options.
  const BuildLambdaOptions({this.arch = 'arm64', this.out = 'build/function.zip'});

  /// The architecture of the function: `arm64` (the default) or `x64`.
  final String arch;

  /// The path of the zip. A relative path starts at the folder of the service.
  final String out;

  /// The architectures that Lambda runs.
  static const architectures = {'arm64', 'x64'};

  /// Parses the options after `cadence build`. Gives `null` if an option is wrong or comes two times.
  static BuildLambdaOptions? tryParse(List<String> rest) {
    if (rest.firstOrNull != 'lambda' || rest.length.isEven) return null;
    final values = <String, String>{};
    for (var index = 1; index < rest.length; index += 2) {
      final (name, value) = (rest[index], rest[index + 1]);
      if (!_names.contains(name) || value.isEmpty || value.startsWith('-') || values.containsKey(name)) return null;
      values[name] = value;
    }
    final arch = values['--arch'] ?? 'arm64';
    if (!architectures.contains(arch)) return null;
    return BuildLambdaOptions(arch: arch, out: values['--out'] ?? 'build/function.zip');
  }

  static const _names = {'--arch', '--out'};
}

/// Compiles `bin/bootstrap.dart` of the [service] for Linux on the [arch] to the [program] file.
typedef LambdaCompile = Future<Checked<void>> Function(Directory service, String arch, File program);

/// Builds the zip of the function for AWS Lambda, and gives the exit code.
///
/// The command does these steps:
///
/// 1. Compile `bin/bootstrap.dart` in [directory] for Linux on the architecture of the [options], in a temporary folder.
/// 2. Write the zip with the program `bootstrap` and the mode `0755`, the same on each operating system.
/// 3. Delete the temporary folder. The folder of the zip gets only the zip.
///
/// The exit code is [exitOk] if the command wrote the zip, [exitConfig] if there is no `bin/bootstrap.dart`, and
/// [exitProblem] if the compile or the write fails. This method does not throw.
Future<int> buildLambda(
  BuildLambdaOptions options, {
  required Directory directory,
  required StringSink out,
  required StringSink err,
  LambdaCompile compile = compileBootstrap,
}) async {
  if (!File('${directory.path}/bin/bootstrap.dart').existsSync()) {
    err.writeln('cadence build: there is no bin/bootstrap.dart in ${directory.path}.');
    return exitConfig;
  }
  final zip = File(p.isAbsolute(options.out) ? options.out : p.join(directory.path, options.out));
  final Directory work;
  try {
    work = await Directory.systemTemp.createTemp('cadence_build_');
  } on Object catch (error) {
    err.writeln('cadence build: the temporary folder was not made: $error');
    return exitProblem;
  }
  final program = File('${work.path}/bootstrap');
  final code = switch (await compile(directory, options.arch, program)) {
    Pass() => await _writeZip(program, zip, out: out, err: err),
    Fail(:final issues) => _notCompiled(issues, options.arch, err),
  };
  await _remove(work);
  return code;
}

/// Writes the [issues] of a compile for the [arch] that failed to [err], and gives the exit code.
int _notCompiled(Issues issues, String arch, StringSink err) {
  err.writeln('cadence build: bin/bootstrap.dart did not compile for Linux on $arch.');
  for (final issue in issues) {
    err.writeln('  - ${issue.describe()}');
  }
  return exitProblem;
}

Future<int> _writeZip(File program, File zip, {required StringSink out, required StringSink err}) async {
  try {
    await zip.parent.create(recursive: true);
    await zip.writeAsBytes(lambdaZip(await program.readAsBytes()));
  } on Object catch (error) {
    err.writeln('cadence build: the zip ${zip.path} was not written: $error');
    return exitProblem;
  }
  out.writeln('Wrote ${zip.path}: bootstrap for Linux, with the mode 0755.');
  return exitOk;
}

/// Deletes the temporary [folder]. If the delete fails, the operating system deletes the folder later.
Future<void> _remove(Directory folder) async {
  try {
    await folder.delete(recursive: true);
  } on Object {
    // The zip is written, so the result does not change.
  }
}

/// Compiles `bin/bootstrap.dart` of the [service] with `dart compile exe` for Linux on the [arch].
///
/// The Dart SDK compiles for Linux from macOS, Windows or Linux. This function does not throw.
Future<Checked<void>> compileBootstrap(Directory service, String arch, File program) async {
  final arguments = _compileArguments(arch, program);
  final dart = findDart().andThen((dart) => dart.check(arguments).map((_) => dart));
  if (dart case Fail(:final issues)) return Fail(issues);
  final found = dart.valueOrNull!;
  try {
    final result = await Process.run(found.path, arguments, workingDirectory: service.path, runInShell: found.shell);
    if (result.exitCode == 0) return Checked.ok;
    return Fail(Issues.single(const Unavailable(), hint: Because('${result.stdout}${result.stderr}'.trim())));
  } on Object catch (error) {
    return Fail(Issues.single(const Unavailable(), hint: Because('The program dart did not run: $error.')));
  }
}

/// Gives the arguments of `dart` that compile the bootstrap for Linux on the [arch] to the [program] file.
List<String> _compileArguments(String arch, File program) => [
  ...['compile', 'exe', 'bin/bootstrap.dart', '-o', program.path],
  ...['--target-os', 'linux', '--target-arch', arch],
];
