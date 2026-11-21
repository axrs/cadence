/// Serves the shop on a local machine with the cadence HTTP server, in worker processes under one supervisor.
///
/// Run `dart run bin/cadence_server.dart` in `examples/shop/shop_service`. The server listens on `localhost:8080`.
/// Set `PORT` to use a different port, and `WORKERS` to use a different number of workers. The default is one
/// worker for each processor. The environment variables of `bin/server.dart` also apply, but this server has no
/// admin port and no outbox relay.
library;

import 'package:cadence_server/cadence_server.dart';
import 'package:cadence_shelf/cadence_shelf.dart' show configOrExit;
import 'package:shop_service/shop_service.dart';

import 'server.dart';

/// Starts the supervisor, which starts the workers. Each worker builds the shop with [buildLocalShop].
Future<void> main(List<String> args) {
  final config = configOrExit(ShopConfig.fromEnvironment());
  return serveCadence<ShopRoot, ShopDeps>(
    () => buildLocalShop(config),
    port: config.port,
    workers: config.workers,
    args: args,
  );
}
