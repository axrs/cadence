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

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shop_service/shop_service.dart';

/// Reads the configuration, opens the root, builds the app, and serves it until the process stops.
///
/// If a variable of the environment is bad, for example `PORT=80a`, the server writes each issue and exits with 78.
Future<void> main() {
  final config = configOrExit(ShopConfig.fromEnvironment());
  return serveShelf<ShopRoot, ShopDeps>(
    () => buildLocalShop(config),
    port: config.port,
    adminPort: config.adminPort,
    // After a batch with no entries, the relay waits for 5 seconds.
    relay: const RelayOptions(idle: Duration(seconds: 5)),
  );
}

/// Builds the shop with the root and the log format of the [config]. `bin/relic_server.dart` uses it too.
Future<Checked<App<ShopRoot, ShopDeps>>> buildLocalShop(ShopConfig config) => config.openRoot().andThen(
  (ShopRoot root) => buildShopApp(
    root,
    auth: StaffAuthenticator.local(),
    metrics: MetricRegistry(),
    observability: Observability(
      logs: LogPolicy(outputs: [LogOutputs.stdout(format: config.logFormat)]),
    ),
  ),
);
