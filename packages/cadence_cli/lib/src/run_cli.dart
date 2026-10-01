/// The entry point of the `cadence` command.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'check_command.dart';
import 'dev_command.dart';
import 'exit_codes.dart';
import 'routes_command.dart';

/// The text that tells how to use the command.
const usage = '''
Usage: cadence <command> [options]

Commands:
  check    Build the app with the tooling root, and compare the contract snapshots with their files.
  dev      Serve the app on localhost with the dev root. Set PORT to change the port from 8080.
  routes   List the routes of the app.
           --json        Write the listing as JSON.
           --anonymous   List only the routes that an anonymous caller can call.''';

/// The options of each command.
const _options = {
  'check': <String>{},
  'dev': <String>{},
  'routes': {'--json', '--anonymous'},
};

/// Runs the `cadence` command with the [arguments] in the [directory], and gives the exit code.
///
/// The first argument is the command, and the other arguments are its options. If there is no command, writes
/// [usage] to [out] and gives [exitOk]. If the command or an option is unknown, writes [usage] to [err] and gives
/// [exitUsage]. Each option can occur one time only.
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
  final options = arguments.skip(1).toSet();
  final known = _options[command];
  if (known == null || !known.containsAll(options) || options.length != arguments.length - 1) {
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
  final service = directory ?? Directory.current;
  return switch (command) {
    'dev' => dev(config, directory: service, runner: runner, err: errors),
    'routes' => routes(
      config,
      directory: service,
      runner: runner,
      out: output,
      err: errors,
      json: options.contains('--json'),
      anonymous: options.contains('--anonymous'),
    ),
    _ => check(config, directory: service, runner: runner, out: output, err: errors),
  };
}

/// Gives one line for the [issue]: the code, the path, and the reason, if there is one.
String issueLine(Issue issue) => [
  '  - ${issue.code}',
  ' at ${issue.at.pointer}',
  if (issue.hint case Because(:final reason)) ': $reason',
].join();
