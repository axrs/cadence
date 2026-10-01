/// The entry point of the `cadence` command.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'cadence_config.dart';

/// The exit code for a correct run.
const exitOk = 0;

/// The exit code for a problem that the command found, for example a failed check.
const exitProblem = 1;

/// The exit code for an error in the configuration: `EX_CONFIG` of `sysexits.h`.
const exitConfig = 78;

/// Runs the `cadence` command with the [arguments] in the [directory], and gives the exit code.
///
/// The command reads `cadence.yaml` first. If the file has a problem, writes each issue to [err] and gives
/// [exitConfig]. This method does not throw.
Future<int> runCli(List<String> arguments, {Directory? directory, StringSink? out, StringSink? err}) async {
  final output = out ?? stdout;
  final errors = err ?? stderr;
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
  output
    ..writeln('app: ${config.app}')
    ..writeln('tooling: ${config.tooling}');
  if (config.dev case final dev?) output.writeln('dev: $dev');
  return exitOk;
}

/// Gives one line for the [issue]: the code, the path, and the reason, if there is one.
String issueLine(Issue issue) => [
  '  - ${issue.code}',
  ' at ${issue.at.pointer}',
  if (issue.hint case Because(:final reason)) ': $reason',
].join();
