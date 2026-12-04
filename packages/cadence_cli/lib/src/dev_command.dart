/// The command `cadence dev`.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'exit_codes.dart';
import 'local_issuer_seed.dart';

/// Runs `cadence dev` for the [config] of the service in [directory], and gives the exit code.
///
/// The command serves the app on `localhost` with the dev root, the authenticator of `auth.dev`, and
/// `SecurityPolicy.relaxed()`. The server runs until you press Ctrl+C. The port is [port], or the environment
/// variable `PORT`, or 8080. If the app has jobs, the command also runs them in the same process.
///
/// If [clockSpeed] is not `null`, [clockSpeed] seconds pass in each second for the jobs and the stores of the dev
/// root. Then the dev root must have a `clock` parameter.
///
/// If [localAuth] is `true`, the app gets the authenticator of `auth.local` with the local issuer. Then
/// `cadence token` gives the tokens. If the configuration has no `auth.local`, the exit code is [exitConfig].
///
/// The exit code is:
///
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
  bool localAuth = false,
  int? port,
}) async {
  final devRoot = config.dev;
  if (devRoot == null) {
    err.writeln(
      '  - cadence.required at /roots/dev: cadence dev needs a dev root. Add roots.dev to ${CadenceConfig.fileName}',
    );
    return exitConfig;
  }
  DevLocalAuth? local;
  if (localAuth) {
    final (code, auth) = await _localSeed(config, directory, err);
    if (code != null) return code;
    local = auth;
  }
  final source = devRunnerSource(config, devRoot: devRoot, clockSpeed: clockSpeed, localAuth: local);
  return runner.serve(directory, 'dev', source, environment: {if (port != null) 'PORT': '$port'});
}

/// Makes the key of the local issuer for `cadence dev --auth local`. Gives the function of `auth.local`, and the file
/// that holds the key.
///
/// If the config has no `auth.local`, or the key cannot be made, writes why to [err] and gives the exit code.
Future<(int?, DevLocalAuth?)> _localSeed(CadenceConfig config, Directory directory, StringSink err) async {
  final authenticator = config.localAuth;
  if (authenticator == null) {
    err.writeln(
      '  - cadence.required at /auth/local: cadence dev --auth local needs auth.local in ${CadenceConfig.fileName}',
    );
    return (exitConfig, null);
  }
  switch (await localIssuerSeed(directory)) {
    case Fail(:final issues):
      err.writeln('cadence dev did not get the key of the local issuer.');
      for (final issue in issues) {
        if (issue.hint case Because(:final reason)) err.writeln(reason);
      }
      return (exitProblem, null);
    case Pass():
      // The runner reads the seed from the file. Thus its source does not hold the seed.
      return (null, (authenticator: authenticator, seedFile: localIssuerFile(directory)));
  }
}
