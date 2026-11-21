/// Serves the shop on a local machine with relic, not shelf.
///
/// Run `dart run bin/relic_server.dart` in `examples/shop/shop_service`. The environment variables, the ports and the
/// output are the same as for `bin/server.dart`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:cadence_shelf/cadence_shelf.dart' show configOrExit;
import 'package:shop_service/shop_service.dart';

import 'server.dart';

/// Opens the root, builds the app, and serves it with relic until the process stops.
Future<void> main() {
  final config = configOrExit(ShopConfig.fromEnvironment());
  return serveRelic<ShopRoot, ShopDeps>(
    () => buildLocalShop(config),
    port: config.port,
    adminPort: config.adminPort,
    // After a batch with no entries, the relay waits for 5 seconds.
    relay: const RelayOptions(idle: Duration(seconds: 5)),
  );
}
