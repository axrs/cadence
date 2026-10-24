/// Serves the recipe on a local machine, with the job workers in the same process.
///
/// Run `dart run bin/server.dart` with `STRIPE_WEBHOOK_SECRET`, then send an event with
/// `cadence webhook send stripe payment_intent.succeeded --secret <the same secret>`. The server listens on
/// `localhost:8080`. Set `PORT` to use a different port.
library;

import 'dart:io';

import 'package:cadence_shelf/cadence_shelf.dart';
import 'package:cookbook_webhook_to_job/app.dart';
import 'package:cookbook_webhook_to_job/payments.dart';

Future<void> main() => serveShelf(
  () async => buildPaymentsApp(
    PaymentsRoot(secrets: [?Platform.environment['STRIPE_WEBHOOK_SECRET']], orders: {'ord_1': OrderState.open}),
  ),
  port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  jobs: true,
);
