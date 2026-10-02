/// The command `cadence dev`.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'dev_postgres.dart';
import 'exit_codes.dart';
import 'local_issuer_seed.dart';

/// Runs `cadence dev` for the [config] of the service in [directory], and gives the exit code.
///
/// The command serves the app on `localhost` with the dev root, the authenticator of `auth.dev`, and
/// `SecurityPolicy.relaxed()`. The server runs until you press Ctrl+C. The port is the environment variable
/// `PORT`, or 8080. If the app has jobs, the command also runs them in the same process.
///
/// If [clockSpeed] is not `null`, [clockSpeed] seconds pass in each second for the jobs and the stores of the dev
/// root. Then the dev root must have a `clock` parameter.
///
/// If [localAuth] is `true`, the app gets the authenticator of `auth.local` with the local issuer. Then
/// `cadence token` gives the tokens. If the configuration has no `auth.local`, the exit code is [exitConfig].
///
/// If [services] contains `postgres`, the command starts Postgres in a container with [startPostgres] before the
/// runner. The runner gets the URL of the database in the environment variable `DATABASE_URL`. The dev root reads
/// it, makes its tables, and adds its data. On Ctrl+C, the command stops the runner and removes the container. If
/// the container does not start, the exit code is [exitProblem].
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
  bool localAuth = false,
  Set<String> services = const {},
  Future<Checked<DevPostgres>> Function() startPostgres = DevPostgres.start,
}) async {
  if (config.dev == null) {
    err.writeln(
      '  - cadence.required at /roots/dev: cadence dev needs a dev root. Add roots.dev to ${CadenceConfig.fileName}',
    );
    return exitConfig;
  }
  List<int>? seed;
  if (localAuth) {
    if (config.localAuth == null) {
      err.writeln(
        '  - cadence.required at /auth/local: cadence dev --auth local needs auth.local in ${CadenceConfig.fileName}',
      );
      return exitConfig;
    }
    switch (await localIssuerSeed(directory)) {
      case Fail(:final issues):
        err.writeln('cadence dev did not get the key of the local issuer.');
        for (final issue in issues) {
          if (issue.hint case Because(:final reason)) err.writeln(reason);
        }
        return exitProblem;
      case Pass(:final value):
        seed = value;
    }
  }
  final source = devRunnerSource(config, clockSpeed: clockSpeed, localSeed: seed);
  if (!services.contains('postgres')) return runner.serve('dev', source, directory);

  err.writeln('cadence dev: Postgres starts in a container.');
  final DevPostgres postgres;
  switch (await startPostgres()) {
    case Fail(:final issues):
      err.writeln('cadence dev did not start Postgres.');
      for (final issue in issues) {
        if (issue.hint case Because(:final reason)) err.writeln(reason);
      }
      return exitProblem;
    case Pass(:final value):
      postgres = value;
  }
  err.writeln('cadence dev: Postgres is at ${postgres.url} (DATABASE_URL).');
  // Stop the runner on Ctrl+C, so that the command can remove the container before it stops.
  final interrupted = Completer<void>();
  final signals = [
    for (final signal in [ProcessSignal.sigint, if (!Platform.isWindows) ProcessSignal.sigterm])
      signal.watch().listen((_) {
        if (!interrupted.isCompleted) interrupted.complete();
      }),
  ];
  try {
    final code = await runner.serve(
      'dev',
      source,
      directory,
      environment: {'DATABASE_URL': postgres.url},
      stop: interrupted.future,
    );
    return interrupted.isCompleted ? exitOk : code;
  } finally {
    for (final signal in signals) {
      await signal.cancel();
    }
    await postgres.stop();
    err.writeln('cadence dev: the Postgres container is removed.');
  }
}
