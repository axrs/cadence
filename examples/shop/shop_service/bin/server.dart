/// Serves the shop on a local machine.
///
/// Run `dart run bin/server.dart` in `examples/shop/shop_service`. The server listens on `localhost:8080`. Set the
/// environment variable `PORT` to use a different port. Press Ctrl+C to stop the server.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shop_service/shop_service.dart';

Future<void> main() => serveShelf<ShopRoot, ShopDeps>(
  // The same `buildShopApp` as each other runtime. Only the root and the authenticator change.
  () => localRoot().andThen((ShopRoot root) => buildShopApp(root, auth: const NoAuthenticator<ShopDeps>())),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
