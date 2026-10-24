/// The program of a cadence server: the supervisor and the worker roles.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_io/cadence_io.dart';

import 'server_worker.dart';
import 'supervisor.dart';

/// The environment variable that tells a process that it is a worker, and its index.
const workerVariable = 'CADENCE_WORKER';

/// The exit code for an error in the configuration: `EX_CONFIG` of `sysexits.h`.
const _exitConfig = 78;

/// Serves the app that [build] makes, in [workers] processes under one supervisor.
///
/// One program has two roles:
///
/// - **The supervisor.** The program that you start. It starts each worker with the same executable and script, and
///   the variable `CADENCE_WORKER=<n>`. It does not build the app.
/// - **A worker.** A process with `CADENCE_WORKER`. It builds its own app with [build], and serves it. It does not
///   start workers. Thus the roots, the pools and the connections are for each process.
///
/// Until the supervisor shares one port, the worker `n` listens on [port] + `n` on [host]. If [port] is `0`, each
/// worker takes a free port. Each worker writes `Worker <n> listening on <url>` to the standard output. The worker
/// 0 also writes the route listing first.
///
/// If the app does not build in the worker 0, the worker writes the issues to the standard error, and the
/// supervisor exits with the code 78. If a worker exits later, the supervisor starts it again with a
/// [RestartBackoff]. See [Supervisor].
///
/// The default [workers] is the number of processors. The [clientIp] strategy decides the address of each client.
/// Give the [args] of `main` to give them to each worker.
Future<void> serveCadence<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  Object host = 'localhost',
  int port = 8080,
  int? workers,
  ClientIp clientIp = const ClientIp.socket(),
  List<String> args = const [],
}) async {
  if (Platform.environment[workerVariable] case final role?) {
    final code = await runWorker(build, index: int.tryParse(role) ?? 0, host: host, port: port, clientIp: clientIp);
    // If the worker serves, the open server keeps the process alive.
    if (code != null) exit(code);
    return;
  }
  final supervisor = Supervisor(
    workers: workers ?? Platform.numberOfProcessors,
    spawn: (index) => Process.start(
      Platform.resolvedExecutable,
      [...workerArguments(), ...args],
      environment: {workerVariable: '$index'},
    ),
  );
  exit(await supervisor.run());
}

/// Gives the arguments that start this program again: the options of the VM and the script, or nothing for a
/// compiled executable.
List<String> workerArguments() {
  if (const bool.fromEnvironment('dart.vm.product')) return const [];
  final vm = Platform.executableArguments;
  return [
    ...vm,
    if (Platform.packageConfig case final config? when !vm.any((option) => option.startsWith('--packages')))
      '--packages=$config',
    Platform.script.toFilePath(),
  ];
}

/// Runs the role of the worker with the [index]: builds the app with [build], and serves it.
///
/// If the app does not build, writes each issue to [err], and gives the exit code 78. If the port does not open,
/// writes the reason to [err], and gives the exit code 1. Otherwise serves the app, and gives `null`. The defaults
/// of [out] and [err] are the standard output and the standard error. This function does not throw.
Future<int?> runWorker<R, D>(
  Future<Checked<App<R, D>>> Function() build, {
  required int index,
  Object host = 'localhost',
  int port = 8080,
  ClientIp clientIp = const ClientIp.socket(),
  StringSink? out,
  StringSink? err,
}) async {
  final output = out ?? stdout;
  final errors = err ?? stderr;
  Checked<App<R, D>> built;
  try {
    built = await build();
  } on Object catch (error, stackTrace) {
    built = Fail(Issues.single(Unexpected(error, stackTrace)));
  }
  final App<R, D> app;
  switch (built) {
    case Fail(:final issues):
      errors.writeln('The app did not build. Issues: ${issues.length}.');
      for (final issue in issues) {
        errors.writeln(_line(issue));
      }
      return _exitConfig;
    case Pass(:final value):
      app = value;
  }
  if (index == 0) {
    output
      ..writeln(app.describe())
      ..writeln();
  }
  switch (await ServerWorker.start(app, host: host, port: port == 0 ? 0 : port + index, clientIp: clientIp)) {
    case Fail(:final issues):
      errors.writeln(_line(issues.first));
      return 1;
    case Pass(value: final worker):
      output.writeln('Worker $index listening on ${worker.url}');
      return null;
  }
}

String _line(Issue issue) => [
  '  - ${issue.code}',
  ' at ${issue.at.pointer}',
  if (issue.hint case Because(:final reason)) ': $reason',
].join();
