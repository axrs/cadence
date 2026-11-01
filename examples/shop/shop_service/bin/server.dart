/// Serves the shop on a local machine.
///
/// Run `dart run bin/server.dart` in `examples/shop/shop_service`. The server listens on `localhost:8080`. Set the
/// environment variable `PORT` to use a different port. Press Ctrl+C to stop the server.
///
/// Set `DATABASE_URL` to serve the shop on a Postgres database, or `DATABASE_PATH` to serve it on a SQLite file. Else
/// the database is in memory.
///
/// Set `SHOP_COMMIT_DELAY_MS` to make each commit wait, for example `2000`. Then two requests that you send at the
/// same time change the same row, and the engine runs one of them again.
///
/// Set `SHOP_LOG_FORMAT` to `text` or `logfmt` to change the format of the log on the standard output. The default
/// is `jsonl`, one JSON object on each line.
///
/// Set `SHOP_MINIMUM_CLIENT_VERSION` to stop older clients, for example `3`. Then a request with no `Api-Version`, or
/// with a version less than 3, gets `400`.
///
/// The server serves the admin routes on `localhost:8081`: `/_admin/ping`, `/_admin/health`, `/_admin/metrics` and
/// `/_admin/info`. Set `SHOP_ADMIN_PORT` to use a different port. The main port does not serve them.
///
/// The server writes each published event to the log. The server also runs the outbox relay. It delivers each outbox
/// entry that the engine did not deliver after the response.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shop_service/shop_service.dart';

/// Opens the root, builds the app, and serves it until the process stops.
Future<void> main() => serveShelf<ShopRoot, ShopDeps>(
  buildLocalShop,
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  adminPort: int.tryParse(Platform.environment['SHOP_ADMIN_PORT'] ?? '') ?? 8081,
  // After a batch with no entries, the relay waits for 5 seconds.
  relay: const RelayOptions(idle: Duration(seconds: 5)),
);

/// Builds the shop with the local root and the settings of the environment variables. `bin/relic_server.dart` uses
/// it too.
Future<Checked<App<ShopRoot, ShopDeps>>> buildLocalShop() => _root().andThen(
  (ShopRoot root) => buildShopApp(
    root,
    auth: StaffAuthenticator.local(),
    metrics: MetricRegistry(),
    observability: Observability(
      logs: LogPolicy(outputs: [LogOutputs.stdout(format: _format(Platform.environment['SHOP_LOG_FORMAT']))]),
    ),
  ),
);

/// Opens the root of the database that the environment names.
///
/// If `DATABASE_URL` has a value, the root is on that Postgres database. Else, if `DATABASE_PATH` has a value, the
/// root is on that SQLite file. Else the root has a database in memory, with the delay of `SHOP_COMMIT_DELAY_MS`.
Future<Checked<ShopRoot>> _root() {
  final env = Platform.environment;
  final minimum = int.tryParse(env['SHOP_MINIMUM_CLIENT_VERSION'] ?? '');
  return switch ((env['DATABASE_URL'], env['DATABASE_PATH'])) {
    (final url?, _) when url.isNotEmpty => postgresRoot(url, log: stdout.writeln, minimumClientVersion: minimum),
    (_, final path?) when path.isNotEmpty => sqliteRoot(path, log: stdout.writeln, minimumClientVersion: minimum),
    _ => localRoot(
      commitDelay: Duration(milliseconds: int.tryParse(env['SHOP_COMMIT_DELAY_MS'] ?? '') ?? 0),
      log: stdout.writeln,
      minimumClientVersion: minimum,
    ),
  };
}

/// The format with the [name], for example `text`. If no format has the name, gives `LogFormat.jsonl`.
LogFormat _format(String? name) => LogFormat.values.where((format) => format.name == name).firstOrNull ?? .jsonl;
