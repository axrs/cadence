/// The containers of `cadence dev --with`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

/// A service in a container that `cadence dev --with` starts before the runner.
abstract interface class DevService {
  /// The name of the service in the messages, for example `Postgres`.
  String get title;

  /// Where the runner finds the service, as a sentence for the messages.
  String get description;

  /// The environment variables that the runner gets.
  Map<String, String> get environment;

  /// Removes the container and its data. This method does not throw.
  Future<void> stop();
}

/// Gives the first runtime of [runtimes] that this machine has, or `null`.
Future<String?> containerRuntime(List<String> runtimes) async {
  for (final runtime in runtimes) {
    if ((await runContainerTool(runtime, ['version']))?.exitCode == 0) return runtime;
  }
  return null;
}

/// Runs the [runtime] with the [arguments]. If the runtime is not installed, gives `null`. This method does not
/// throw.
Future<ProcessResult?> runContainerTool(String runtime, List<String> arguments) async {
  try {
    return await Process.run(runtime, arguments);
  } on ProcessException {
    return null;
  }
}

/// Gives the port on `127.0.0.1` that the runtime published for the [containerPort] of the container [id], or
/// `null`.
Future<int?> publishedPort(String runtime, String id, int containerPort) async {
  final address = await runContainerTool(runtime, ['port', id, '$containerPort/tcp']);
  final text = address == null ? '' : (address.stdout as String).trim().split('\n').first;
  return int.tryParse(text.substring(text.lastIndexOf(':') + 1));
}

/// Gives a `Fail` with `Unavailable` and the [reason].
Checked<Never> unavailable(String reason) => Fail(Issues.of(Issue(const Unavailable(), hint: Because(reason))));
