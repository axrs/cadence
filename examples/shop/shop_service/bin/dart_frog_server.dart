/// Serves the shop with the `serve` of dart_frog, in mode B: one catch-all handler, `cadenceApp`.
///
/// Run `dart run bin/dart_frog_server.dart`. The server listens on `localhost:8080`. Set the environment variable
/// `PORT` to use a different port. Press Ctrl+C to stop the server. The load benchmark uses this script. It has no
/// admin port, no jobs and no relay.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart' hide RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:cadence_shelf/cadence_shelf.dart' show configOrExit;
import 'package:dart_frog/dart_frog.dart' as frog;
import 'package:shop_service/shop_service.dart';

import 'server.dart';

Future<void> main() => serveDartFrog(cadenceApp);

/// Builds the shop, and serves it with [handler] and the `serve` of dart_frog.
///
/// If the shop does not build, writes the issues to the standard error and gives the exit code 78. On `SIGINT`,
/// the server stops, and the after-response work drains.
Future<void> serveDartFrog(frog.Handler handler) async {
  final config = configOrExit(ShopConfig.fromEnvironment());
  final App<ShopRoot, ShopDeps> app;
  switch (await buildLocalShop(config)) {
    case Pass(:final value):
      app = value;
    case Fail(:final issues):
      for (final issue in issues) {
        stderr.writeln(issue);
      }
      exitCode = 78;
      return;
  }
  final queue = AfterResponseQueue();
  final server = await frog.serve(
    handler.use(cadenceProvider(() => Pass(app), afterResponse: queue)),
    InternetAddress.loopbackIPv4,
    config.port,
  );
  stdout.writeln('Listening on http://localhost:${server.port}');
  await ProcessSignal.sigint.watch().first;
  await server.close();
  await queue.drain();
}
