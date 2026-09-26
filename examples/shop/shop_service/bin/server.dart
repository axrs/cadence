/// Serves the shop on a local machine.
///
/// Run `dart run bin/server.dart` in `examples/shop/shop_service`. The server listens on `localhost:8080`. Set the
/// environment variable `PORT` to use a different port. Press Ctrl+C to stop the server.
///
/// Set `SHOP_COMMIT_DELAY_MS` to make each commit wait, for example `2000`. Then two requests that you send at the
/// same time change the same row, and the engine runs one of them again.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shop_service/shop_service.dart';

Future<void> main() => serveShelf<ShopRoot, ShopDeps>(
  // The same `buildShopApp` as each other runtime. Only the root and the authenticator change.
  () => localRoot(
    commitDelay: Duration(milliseconds: int.tryParse(Platform.environment['SHOP_COMMIT_DELAY_MS'] ?? '') ?? 0),
  ).andThen((ShopRoot root) => buildShopApp(root, auth: const NoAuthenticator<ShopDeps>())),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);
