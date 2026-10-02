/// The command `cadence dev`.
library;

import 'dart:io';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';

/// Runs `cadence dev` for the [config] of the service in [directory], and gives the exit code.
///
/// The command serves the app on `localhost` with the dev root, the authenticator of `auth.dev`, and
/// `SecurityPolicy.relaxed()`. The server runs until you press Ctrl+C. The port is the environment variable
/// `PORT`, or 8080. If the app has jobs, the command also runs them in the same process.
///
/// If [clockSpeed] is not `null`, [clockSpeed] seconds pass in each second for the jobs and the stores of the dev
/// root. Then the dev root must have a `clock` parameter.
///
/// The exit code is:
///
/// - [exitOk] if the server stopped on Ctrl+C.
/// - [exitConfig] if the configuration has no dev root, or the app does not build.
/// - The exit code of the runner for each other problem, for example 1 if the port does not open.
///
/// This method does not throw.
Future<int> dev(
  CadenceConfig config, {
  required Directory directory,
  required AppRunner runner,
  required StringSink err,
  num? clockSpeed,
}) async {
  if (config.dev == null) {
    err.writeln(
      '  - cadence.required at /roots/dev: cadence dev needs a dev root. Add roots.dev to ${CadenceConfig.fileName}',
    );
    return exitConfig;
  }
  return runner.serve('dev', devRunnerSource(config, clockSpeed: clockSpeed), directory);
}
