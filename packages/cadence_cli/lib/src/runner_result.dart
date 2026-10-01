/// The parts of a command that run the app and read the result of the runner.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';

/// Runs the runner [source] of the [command], and gives its result.
///
/// If the runner gives no result, writes the reason to [err], and gives [exitProblem] with no result. If the result
/// has an `error`, writes it to [err], and gives [exitConfig] with no result. Else gives the result and [exitOk].
/// This method does not throw.
Future<(Map<String, Object?>?, int)> runRunner(
  String command,
  String source,
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink err,
}) async {
  switch (await runner.run(command, source, directory)) {
    case Fail(:final issues):
      err.writeln('cadence $command could not build the app.');
      for (final issue in issues) {
        if (issue.hint case Because(:final reason)) err.writeln(reason);
      }
      return (null, exitProblem);
    case Pass(value: final result):
      if (result['error'] case final String error) {
        err
          ..writeln('cadence $command could not build the app with ${config.app} and ${config.tooling}.')
          ..writeln(error);
        return (null, exitConfig);
      }
      return (result, exitOk);
  }
}

/// Gives each object of the list [value]. If [value] is not a list, gives an empty list.
List<Map<String, Object?>> objectsOf(Object? value) => [
  if (value is List<Object?>)
    for (final item in value)
      if (item is Map<String, Object?>) item,
];

/// Writes the [issues] of a runner to [out], each on one line: the code, the pointer and the reason.
void writeIssues(StringSink out, List<Map<String, Object?>> issues) {
  for (final issue in issues) {
    out.writeln(
      [
        '  - ${issue['code']}',
        if (issue['pointer'] case final String pointer when pointer.isNotEmpty) ' at $pointer',
        if (issue['reason'] case final String reason) ': $reason',
      ].join(),
    );
  }
}
