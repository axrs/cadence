/// A throwaway Postgres database in a container, for tests.
library;

import 'dart:io';

import 'package:postgres/postgres.dart';

/// The image of the test database.
const postgresImage = 'postgres:17-alpine';

/// The container runtime on this machine: `docker` or `podman`, or `null` if there is none.
final String? containerRuntime = () {
  for (final runtime in ['docker', 'podman']) {
    try {
      if (Process.runSync(runtime, ['version']).exitCode == 0) return runtime;
    } on ProcessException {
      // The runtime is not installed. Try the next one.
    }
  }
  return null;
}();

/// The reason to skip the tests that need a database, or `null` if a container runtime is available.
final String? skipWithoutRuntime = containerRuntime == null
    ? 'These tests start Postgres in a container. Install Docker or Podman to run them.'
    : null;

/// A Postgres database in a container that the tests start and remove.
final class PgContainer {
  PgContainer._(this._runtime, this.id, this.endpoint);

  final String _runtime;

  /// The id of the container.
  final String id;

  /// The address of the database.
  final Endpoint endpoint;

  /// The address of the database as a URL, with no SSL. Give it to `Pool.withUrl`, or to `DATABASE_URL`.
  String get url =>
      'postgresql://${endpoint.username ?? ''}:${endpoint.password ?? ''}@${endpoint.host}:${endpoint.port}/${endpoint.database}'
      '?sslmode=disable';

  /// Starts a container, and waits until the database accepts connections.
  static Future<PgContainer> start() async {
    final runtime = containerRuntime!;
    final run = await Process.run(runtime, _runArguments);
    if (run.exitCode != 0) throw StateError('$runtime run failed: ${run.stderr}');
    final id = (run.stdout as String).trim();
    final port = await Process.run(runtime, ['port', id, '5432/tcp']);
    final address = (port.stdout as String).trim().split('\n').first;
    final container = PgContainer._(runtime, id, _endpointOf(address));
    await container._ready();
    return container;
  }

  /// The arguments of `run`: a container of [postgresImage] with a label, a password and a free local port.
  static const _runArguments = [
    'run',
    '--detach',
    '--rm',
    '--label',
    'cadence.test=postgres',
    '--env',
    'POSTGRES_PASSWORD=cadence',
    '--publish',
    '127.0.0.1::5432',
    postgresImage,
  ];

  /// Gives the endpoint of the database at the local [address] that `port` gives, for example `127.0.0.1:5432`.
  static Endpoint _endpointOf(String address) => Endpoint(
    host: '127.0.0.1',
    port: int.parse(address.substring(address.lastIndexOf(':') + 1)),
    database: 'postgres',
    username: 'postgres',
    password: 'cadence',
  );

  Future<void> _ready() async {
    final until = DateTime.now().add(const Duration(seconds: 60));
    while (true) {
      try {
        final connection = await Connection.open(
          endpoint,
          settings: const ConnectionSettings(sslMode: .disable),
        );
        await connection.execute('SELECT 1');
        await connection.close();
        break;
      } on Object {
        if (DateTime.now().isAfter(until)) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
    }
  }

  /// Removes the container and its data.
  Future<void> stop() => Process.run(_runtime, ['rm', '--force', id]);
}

/// The old name of [PgContainer].
@Deprecated('Use PgContainer. This name goes away in a later version.')
typedef PostgresContainer = PgContainer;
