/// The Postgres container of `cadence dev --with postgres`.
library;

import 'package:cadence_contract/cadence_contract.dart';

import 'dev_container.dart';

/// A Postgres database in a container, for `cadence dev --with postgres`.
///
/// The container has the label `cadence.dev=postgres`, and the runtime removes it when it stops. Use
/// `docker ps --filter label=cadence.dev` to find a container that a stopped command did not remove.
final class DevPostgres implements DevService {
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

  @override
  String get title => 'Postgres';

  @override
  String get description => 'Postgres is at $url (DATABASE_URL).';

  @override
  Map<String, String> get environment => {'DATABASE_URL': url};

  /// Starts a container with the first runtime of [runtimes] that this machine has, and waits until the database
  /// accepts connections.
  ///
  /// If no runtime is available, the container does not start, or the database is not ready in [timeout], the result
  /// is a `Fail` with `Unavailable` and the reason. Then the container is removed. This method does not throw.
  static Future<Checked<DevPostgres>> start({
    List<String> runtimes = const ['docker', 'podman'],
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final runtime = await containerRuntime(runtimes);
    if (runtime == null) {
      return unavailable('--with postgres needs a container runtime. Install Docker or Podman.');
    }
    final run = await runContainerTool(runtime, [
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
      return unavailable('$runtime did not start $image: ${run?.stderr ?? 'no output'}'.trim());
    }
    final id = (run.stdout as String).trim();
    final port = await publishedPort(runtime, id, 5432);
    final postgres = port == null ? null : DevPostgres._(runtime, id, port);
    if (postgres == null || !await postgres._ready(timeout)) {
      await runContainerTool(runtime, ['rm', '--force', id]);
      return unavailable('the database in the container $id was not ready in ${timeout.inSeconds} seconds');
    }
    return Pass(postgres);
  }

  @override
  Future<void> stop() => runContainerTool(runtime, ['rm', '--force', id]);

  /// Waits until the server accepts TCP connections. The first server of the image accepts only a socket, so this
  /// check waits for the real server.
  Future<bool> _ready(Duration timeout) async {
    final until = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(until)) {
      final check = await runContainerTool(runtime, [
        'exec',
        id,
        'pg_isready',
        '--host',
        '127.0.0.1',
        '--username',
        'postgres',
      ]);
      if (check?.exitCode == 0) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    return false;
  }

  @override
  String toString() => 'DevPostgres($runtime, $id, 127.0.0.1:$port)';
}
