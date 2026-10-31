/// Serves the recipe on a local machine, with the job workers in the same process.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set `PORT` to use a different port.
/// Send `POST /order-exports` with `{"month": "2026-11"}`, then read the `Location` of the `202`.
library;

import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cookbook_export_operation/app.dart';
import 'package:cookbook_export_operation/orders.dart';

Future<void> main() {
  final orders = [
    for (var i = 1; i <= 20; i++) Order(id: 'ord_$i', totalCents: 1000 * i, placedAt: DateTime.utc(2026, 11, i)),
  ];
  return serveShelf(
    () async => buildOrdersApp(OrdersRoot(orders: orders)),
    port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
    jobs: true,
  );
}
