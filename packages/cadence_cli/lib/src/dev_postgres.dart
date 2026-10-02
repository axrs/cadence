/// The Postgres container of `cadence dev --with postgres`.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';

/// A Postgres database in a container, for `cadence dev --with postgres`.
///
/// The container has the label `cadence.dev=postgres`, and the runtime removes it when it stops. Use
/// `docker ps --filter label=cadence.dev` to find a container that a stopped command did not remove.
final class DevPostgres {
  DevPostgres._(this.runtime, this.id, this.port);

  /// The image of the database.
  static const image = 'postgres:17-alpine';

  /// The password of the user `postgres`. The database is open only on `127.0.0.1`.
  static const password = 'cadence';

  /// The container runtime: `docker` or `podman`.
  final String runtime;

  /// The id of the container.
  final String id;

  /// The port of the database on `127.0.0.1`.
  final int port;

  /// The URL of the database. The runner gets it in the environment variable `DATABASE_URL`.
  String get url => 'postgresql://postgres:$password@127.0.0.1:$port/postgres?sslmode=disable';

  /// Starts a container with the first runtime of [runtimes] that this machine has, and waits until the database
  /// accepts connections.
  ///
  /// If no runtime is available, the container does not start, or the database is not ready in [timeout], the result
  /// is a `Fail` with `Unavailable` and the reason. Then the container is removed. This method does not throw.
  static Future<Checked<DevPostgres>> start({
    List<String> runtimes = const ['docker', 'podman'],
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final runtime = await _runtime(runtimes);
    if (runtime == null) {
      return _unavailable('--with postgres needs a container runtime. Install Docker or Podman.');
    }
    final run = await _run(runtime, [
      'run',
      '--detach',
      '--rm',
      '--label',
      'cadence.dev=postgres',
      '--env',
      'POSTGRES_PASSWORD=$password',
      '--publish',
      '127.0.0.1::5432',
      image,
    ]);
    if (run == null || run.exitCode != 0) {
      return _unavailable('$runtime did not start $image: ${run?.stderr ?? 'no output'}'.trim());
    }
    final id = (run.stdout as String).trim();
    final address = await _run(runtime, ['port', id, '5432/tcp']);
    final text = address == null ? '' : (address.stdout as String).trim().split('\n').first;
    final port = int.tryParse(text.substring(text.lastIndexOf(':') + 1));
    final postgres = port == null ? null : DevPostgres._(runtime, id, port);
    if (postgres == null || !await postgres._ready(timeout)) {
      await _run(runtime, ['rm', '--force', id]);
      return _unavailable('the database in the container $id was not ready in ${timeout.inSeconds} seconds');
    }
    return Pass(postgres);
  }

  /// Removes the container and its data. This method does not throw.
  Future<void> stop() => _run(runtime, ['rm', '--force', id]);

  /// Waits until the server accepts TCP connections. The first server of the image accepts only a socket, so this
  /// check waits for the real server.
  Future<bool> _ready(Duration timeout) async {
    final until = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(until)) {
      final check = await _run(runtime, ['exec', id, 'pg_isready', '--host', '127.0.0.1', '--username', 'postgres']);
      if (check?.exitCode == 0) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  static Future<String?> _runtime(List<String> runtimes) async {
    for (final runtime in runtimes) {
      if ((await _run(runtime, ['version']))?.exitCode == 0) return runtime;
    }
    return null;
  }

  /// Runs the [runtime] with the [arguments]. If the runtime is not installed, gives `null`.
  static Future<ProcessResult?> _run(String runtime, List<String> arguments) async {
    try {
      return await Process.run(runtime, arguments);
    } on ProcessException {
      return null;
    }
  }

  static Checked<Never> _unavailable(String reason) =>
      Fail(Issues.of(Issue(const Unavailable(), hint: Because(reason))));

  @override
  String toString() => 'DevPostgres($runtime, $id, 127.0.0.1:$port)';
}
