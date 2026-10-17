/// The command `cadence dev`.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

import 'app_runner.dart';
import 'cadence_config.dart';
import 'dev_aws.dart';
import 'dev_container.dart';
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
/// The command starts each service of [services] in a container before the runner:
///
/// - `postgres` with [startPostgres]. The runner gets the URL of the database in `DATABASE_URL`. The dev root reads
///   it, makes its tables, and adds its data.
/// - `aws` with [startAws], the AWS Emulator. The runner gets the variables of the AWS SDKs, for example
///   `AWS_ENDPOINT_URL` and `AWS_CA_BUNDLE`.
///
/// On Ctrl+C, the command stops the runner and removes the containers. If a container does not start, the command
/// removes the containers that started, and the exit code is [exitProblem].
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
  Future<Checked<DevService>> Function() startPostgres = DevPostgres.start,
  Future<Checked<DevService>> Function() startAws = DevAws.start,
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
  final starts = {'postgres': startPostgres, 'aws': startAws};
  final wanted = [
    for (final name in starts.keys)
      if (services.contains(name)) name,
  ];
  if (wanted.isEmpty) return runner.serve('dev', source, directory);

  final started = <DevService>[];
  Future<void> stopAll() async {
    for (final service in started.reversed) {
      await service.stop();
      err.writeln('cadence dev: the container of ${service.title} is removed.');
    }
  }

  for (final name in wanted) {
    err.writeln('cadence dev: $name starts in a container.');
    switch (await starts[name]!()) {
      case Fail(:final issues):
        err.writeln('cadence dev did not start $name.');
        for (final issue in issues) {
          if (issue.hint case Because(:final reason)) err.writeln(reason);
        }
        await stopAll();
        return exitProblem;
      case Pass(:final value):
        started.add(value);
        err.writeln('cadence dev: ${value.description}');
    }
  }
  // Stop the runner on Ctrl+C, so that the command can remove the containers before it stops.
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
      environment: {for (final service in started) ...service.environment},
      stop: interrupted.future,
    );
    return interrupted.isCompleted ? exitOk : code;
  } finally {
    for (final signal in signals) {
      await signal.cancel();
    }
    await stopAll();
  }
}
