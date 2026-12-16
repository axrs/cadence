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
/// The command serves the app on [host] with the dev root, the authenticator of `auth.dev`, and
/// `SecurityPolicy.relaxed()`. The server runs until you press Ctrl+C. The port is [port], or the environment
/// variable `PORT`, or 8080. If the app has jobs, the command also runs them in the same process.
///
/// If [clockSpeed] is not `null`, [clockSpeed] seconds pass in each second for the jobs and the stores of the dev
/// root. Then the dev root must have a `clock` parameter.
///
/// If [localAuth] is `true`, the app gets the authenticator of `auth.local` with the local issuer. Then
/// `cadence token` gives the tokens. If the configuration has no `auth.local`, the exit code is [exitConfig].
///
/// The runner binds [host], or `localhost` if [host] is `null`. A host that is not a loopback address lets other
/// machines reach the app, so it needs [expose] (D152). Without [expose], the command writes why to [err] and does
/// not start.
///
/// The exit code is:
///
/// - [exitUsage] if [host] is not a loopback address and [expose] is `false`.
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
  String? host,
  bool expose = false,
}) async {
  if (_refusedHost(host, expose: expose, err: err) case final code?) return code;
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
  return runner.serve(directory, 'dev', source, environment: {'PORT': ?port?.toString(), 'HOST': ?host});
}

/// Gives [exitUsage] if [host] is not a loopback address and [expose] is `false`, and writes why to [err]. Else gives
/// `null`.
///
/// `localhost` and each loopback address, for example `127.0.0.1` and `::1`, need no [expose]. A name other than
/// `localhost` needs [expose], because the name can resolve to an address that other machines reach.
int? _refusedHost(String? host, {required bool expose, required StringSink err}) {
  if (host == null || expose || _isLoopback(host)) return null;
  err
    ..writeln('cadence dev did not start: the host $host lets other machines reach the app.')
    ..writeln(
      'They can reach its routes, its devOnly routes, and the internal causes of its problems. '
      'To accept this, give --expose too.',
    );
  return exitUsage;
}

/// Whether [host] is `localhost` or a loopback address.
bool _isLoopback(String host) => host == 'localhost' || (InternetAddress.tryParse(host)?.isLoopback ?? false);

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
