/// Serves the shop on a local machine.
///
/// Run `dart run bin/server.dart` in `examples/shop/shop_service`. The server listens on `localhost:8080`. Set the
/// environment variable `PORT` to use a different port. Press Ctrl+C to stop the server.
///
/// Set `SHOP_COMMIT_DELAY_MS` to make each commit wait, for example `2000`. Then two requests that you send at the
/// same time change the same row, and the engine runs one of them again.
///
/// Set `SHOP_MINIMUM_CLIENT_VERSION` to stop older clients, for example `3`. Then a request with no `Api-Version`, or
/// with a version less than 3, gets `400`.
///
/// The server writes each published event to the log. The server also runs the outbox relay. It delivers each outbox
/// entry that the engine did not deliver after the response.
library;

import 'dart:io';

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shop_service/shop_service.dart';

Future<void> main() => serveShelf<ShopRoot, ShopDeps>(
  () => localRoot(
    commitDelay: Duration(milliseconds: int.tryParse(Platform.environment['SHOP_COMMIT_DELAY_MS'] ?? '') ?? 0),
    log: stdout.writeln,
    minimumClientVersion: int.tryParse(Platform.environment['SHOP_MINIMUM_CLIENT_VERSION'] ?? ''),
  ).andThen((ShopRoot root) => buildShopApp(root, auth: StaffAuthenticator.local())),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  // After a batch with no entries, the relay waits for 5 seconds.
  relay: const RelayOptions(idle: Duration(seconds: 5)),
);
