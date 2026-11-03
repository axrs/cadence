// A test starts this program. The file is not a test.
// ignore_for_file: prefer-correct-test-file-name
/// Serves the shop in two worker processes, for the tests of `serveCadence`.
library;

import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_server/cadence_server.dart';
import 'package:shop_service/shop_service.dart';

/// Builds the shop with the local root, the local staff and no log output.
Future<Checked<App<ShopRoot, ShopDeps>>> buildShop() async => buildShopApp(
  (await localRoot()).valueOrNull!,
  auth: StaffAuthenticator.local(),
  observability: Observability(logs: LogPolicy.json(write: (_) {})),
);

/// Serves the shop on the port of `PORT`, or on a free port. With `--per-worker`, the worker `n` listens on the
/// port + `n`.
Future<void> main(List<String> args) => serveCadence<ShopRoot, ShopDeps>(
  buildShop,
  host: InternetAddress.loopbackIPv4,
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 0,
  workers: 2,
  portMode: args.contains('--per-worker') ? .perWorker : .shared,
  args: args,
);
