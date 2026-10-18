/// Serves the shop on a local machine with relic, not shelf.
///
/// Run `dart run bin/relic_server.dart` in `examples/shop/shop_service`. The environment variables, the ports and the
/// output are the same as for `bin/server.dart`.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_relic/cadence_relic.dart';
import 'package:shop_service/shop_service.dart';

import 'server.dart';

/// Opens the root, builds the app, and serves it with relic until the process stops.
Future<void> main() => serveRelic<ShopRoot, ShopDeps>(
  buildLocalShop,
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  adminPort: int.tryParse(Platform.environment['SHOP_ADMIN_PORT'] ?? '') ?? 8081,
  // After a batch with no entries, the relay waits for 5 seconds.
  relay: const RelayOptions(idle: Duration(seconds: 5)),
);
