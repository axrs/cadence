/// The entry point of the `cadence` command.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'check_command.dart';
import 'exit_codes.dart';

/// The text that tells how to use the command.
const usage = '''
Usage: cadence <command>

Commands:
  check    Build the app with the tooling root, and compare the contract snapshots with their files.''';

/// Runs the `cadence` command with the [arguments] in the [directory], and gives the exit code.
///
/// The first argument is the command. If there is no command, writes [usage] to [out] and gives [exitOk]. If the
/// command is unknown, writes [usage] to [err] and gives [exitUsage].
///
/// The command reads `cadence.yaml` first. If the file has a problem, writes each issue to [err] and gives
/// [exitConfig]. The [runner] runs the app in the package of the service. The default is a [DartAppRunner].
/// This method does not throw.
Future<int> runCli(
  List<String> arguments, {
  Directory? directory,
  StringSink? out,
  StringSink? err,
  AppRunner runner = const DartAppRunner(),
}) async {
  final output = out ?? stdout;
  final errors = err ?? stderr;
  final command = arguments.firstOrNull;
  if (command == null || command == 'help' || command == '--help') {
    output.writeln(usage);
    return exitOk;
  }
  if (command != 'check' || arguments.length > 1) {
    errors
      ..writeln('cadence: unknown command or option: ${arguments.join(' ')}')
      ..writeln(usage);
    return exitUsage;
  }

  final CadenceConfig config;
  switch (await CadenceConfig.load(directory)) {
    case Fail(:final issues):
      errors.writeln('${CadenceConfig.fileName} has problems. Issues: ${issues.length}.');
      for (final issue in issues) {
        errors.writeln(issueLine(issue));
      }
      return exitConfig;
    case Pass(:final value):
      config = value;
  }
  return check(config, directory: directory ?? Directory.current, runner: runner, out: output, err: errors);
}

/// Gives one line for the [issue]: the code, the path, and the reason, if there is one.
String issueLine(Issue issue) => [
  '  - ${issue.code}',
  ' at ${issue.at.pointer}',
  if (issue.hint case Because(:final reason)) ': $reason',
].join();
