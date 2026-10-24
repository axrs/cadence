/// Serves the recipe on a local machine, with the scheduler and the job workers in the same process.
///
/// Run `dart run bin/server.dart`. The server listens on `localhost:8080`. Set `PORT` to use a different port. The
/// scheduler makes the export of the day before at 02:00 UTC, and when the server starts.
library;

import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cookbook_scheduled_export/app.dart';
import 'package:cookbook_scheduled_export/exports.dart';

Future<void> main() {
  final yesterday = DateTime.now().toUtc().subtract(const Duration(days: 1));
  final sales = [
    for (var i = 1; i <= 20; i++)
      Sale(
        id: 'sal_$i',
        sku: i.isEven ? 'lamp' : 'desk',
        quantity: 1 + i % 3,
        amountCents: 1000 * i,
        soldAt: yesterday,
      ),
  ];
  return serveShelf(
    () async => buildExportsApp(ExportsRoot(sales: sales)),
    port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
    jobs: true,
  );
}
