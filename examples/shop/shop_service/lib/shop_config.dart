/// The configuration of the shop, read from the environment with a contract.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'local_root.dart';
import 'postgres_root.dart';
import 'shop_root.dart';
import 'sqlite_root.dart';

/// The values that the servers of the shop read from the environment.
///
/// A missing variable has its default. A bad variable, for example `PORT=80a`, is an issue at `/config/PORT`, and
/// the server does not start. The servers give all the issues together.
final class ShopConfig {
  /// Makes the configuration.
  const ShopConfig({
    this.port = 8080,
    this.adminPort = 8081,
    this.workers,
    this.logFormat = LogFormat.jsonl,
    this.minimumClientVersion,
    this.databaseUrl,
    this.databasePath,
    this.commitDelay = Duration.zero,
  });

  /// `PORT`: the port of the API. The default is 8080. The port 0 lets the system choose a free port.
  final int port;

  /// `SHOP_ADMIN_PORT`: the port of the admin routes. The default is 8081.
  final int adminPort;

  /// `WORKERS`: the number of isolates of `cadence_server`, or `null` for one isolate for each processor.
  final int? workers;

  /// `SHOP_LOG_FORMAT`: `jsonl` (the default), `text` or `logfmt`.
  final LogFormat logFormat;

  /// `SHOP_MINIMUM_CLIENT_VERSION`: the lowest version of a client, or `null` for no minimum.
  final int? minimumClientVersion;

  /// `DATABASE_URL`: a Postgres database. The URL can have a password, so it is a secret.
  final Secret<String>? databaseUrl;

  /// `DATABASE_PATH`: a SQLite file, if there is no `DATABASE_URL`.
  final String? databasePath;

  /// `SHOP_COMMIT_DELAY_MS`: the wait before each commit of the database in memory. The default is no wait.
  final Duration commitDelay;

  /// The contract of the variables.
  static const contract = ConfigContract<ShopConfig>(name: 'ShopConfig', read: _read);

  static Checked<ShopConfig> _read(ObjectReader r) {
    // The port 0 lets the system choose a free port, for example in a test.
    const port = Integer(min: 0, max: 65535);
    final api = r.withDefault('PORT', port, 8080);
    final admin = r.withDefault('SHOP_ADMIN_PORT', port, 8081);
    final workers = r.optional('WORKERS', const Integer(min: 1, max: 256));
    final format = r.withDefault('SHOP_LOG_FORMAT', const Choice(LogFormat.values), LogFormat.jsonl);
    final minimum = r.optional('SHOP_MINIMUM_CLIENT_VERSION', const Integer(min: 1));
    final url = r.optional('DATABASE_URL', const SecretField(TextRule(minLength: 1)));
    final path = r.optional('DATABASE_PATH', const TextRule(minLength: 1));
    final delay = r.withDefault('SHOP_COMMIT_DELAY_MS', const Integer(min: 0, max: 60000), 0);
    return r.build(
      () => ShopConfig(
        port: api.value,
        adminPort: admin.value,
        workers: workers.value,
        logFormat: format.value,
        minimumClientVersion: minimum.value,
        databaseUrl: url.value,
        databasePath: path.value,
        commitDelay: Duration(milliseconds: delay.value),
      ),
    );
  }

  /// Reads the configuration from the [environment]. The default is the environment of the process.
  static Checked<ShopConfig> fromEnvironment([Map<String, String>? environment]) =>
      contract.parse(environment ?? Platform.environment);

  /// Opens the root of the database of this configuration.
  ///
  /// If [databaseUrl] has a value, the root is on that Postgres database. Else, if [databasePath] has a value, the
  /// root is on that SQLite file. Else the root has a database in memory, with the [commitDelay].
  Future<Checked<ShopRoot>> openRoot({void Function(String line) log = _print}) =>
      switch ((databaseUrl, databasePath)) {
        (final url?, _) => postgresRoot(url.value, log: log, minimumClientVersion: minimumClientVersion),
        (_, final path?) => sqliteRoot(path, log: log, minimumClientVersion: minimumClientVersion),
        _ => localRoot(commitDelay: commitDelay, log: log, minimumClientVersion: minimumClientVersion),
      };

  @override
  String toString() => 'ShopConfig(port: $port, adminPort: $adminPort, databaseUrl: ${databaseUrl ?? 'none'})';
}

void _print(String line) => stdout.writeln(line);
