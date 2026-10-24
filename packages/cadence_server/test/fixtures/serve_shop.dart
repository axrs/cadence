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

Future<void> main() =>
    serveCadence<ShopRoot, ShopDeps>(buildShop, host: InternetAddress.loopbackIPv4, port: 0, workers: 2);
