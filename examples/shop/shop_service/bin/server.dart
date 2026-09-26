/// Serves the shop on a local machine.
///
/// Run `dart run bin/server.dart` in `examples/shop/shop_service`. The server listens on `localhost:8080`. Set the
/// environment variable `PORT` to use a different port. Press Ctrl+C to stop the server.
///
/// Set `SHOP_COMMIT_DELAY_MS` to make each commit wait, for example `2000`. Then two requests that you send at the
/// same time change the same row, and the engine runs one of them again.
///
/// The server writes each published event to the log. An `OutboxRelay` runs in the same process. It delivers each
/// outbox entry that the engine did not deliver after the response.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:shop_service/shop_service.dart';

Future<void> main() => serveShelf<ShopRoot, ShopDeps>(
  () async {
    // The same `buildShopApp` as each other runtime. Only the root and the authenticator change.
    final built = await localRoot(
      commitDelay: Duration(milliseconds: int.tryParse(Platform.environment['SHOP_COMMIT_DELAY_MS'] ?? '') ?? 0),
      log: stdout.writeln,
    ).andThen((ShopRoot root) => buildShopApp(root, auth: const NoAuthenticator<ShopDeps>()));
    if (built case Pass(value: final app)) _startRelay(app);
    return built;
  },
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
);

/// Starts a relay with the root, the work and the outbox of the [app]. The relay stops with the process.
///
/// After a batch with no entries, the relay waits for 5 seconds. It writes a line to the log for each batch with
/// entries, and for each failed claim.
void _startRelay(App<ShopRoot, ShopDeps> app) {
  final relay = switch (OutboxRelay.of(app)) {
    Pass(:final value) => value,
    // `buildShopApp` gives an outbox and a unit of work, so this does not occur.
    Fail() => null,
  };
  unawaited(relay?.runForever(idle: const Duration(seconds: 5), onBatch: _logBatch));
}

void _logBatch(Checked<RelayReport> result) {
  final fields = switch (result) {
    Pass(value: final report) when report.claimed == 0 => null,
    Pass(value: final report) => {
      'level': report.failed == 0 ? 'info' : 'warn',
      'message': 'The relay delivered a batch.',
      'claimed': report.claimed,
      'delivered': report.delivered,
      'failed': report.failed,
      'dead': report.dead.length,
    },
    Fail(:final issues) => {
      'level': 'error',
      'message': 'The relay did not claim a batch.',
      'issues': [for (final issue in issues) issue.code],
    },
  };
  if (fields == null) return;
  stdout.writeln(jsonEncode({'time': DateTime.now().toUtc().toIso8601String(), ...fields}));
}
