/// The samples of the checklist for production.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';

import '../concepts/architecture.dart';

// #docregion serve
/// Serves the notes behind one load balancer, with the admin routes on a private port.
///
/// The server listens on each interface, and takes the address of the client from the load balancer. After
/// `SIGTERM`, it gives the open requests 25 seconds to finish.
Future<void> serveInProduction(NotesDeps root) => serveShelf(
  () async => buildNotesApp(root),
  host: '0.0.0.0',
  port: 8080,
  clientIp: const ClientIp.fromForwarded(trustedHops: 1),
  adminPort: 9090,
  shutdownTimeout: const Duration(seconds: 25),
);
// #enddocregion serve

// #docregion available
/// Gives `503` with `Retry-After` while the [maintenance] flag is on. The check is quick and does no I/O.
SystemPolicy maintenancePolicy(bool Function() maintenance) => SystemPolicy(
  isServiceAvailable: () =>
      maintenance() ? Fail(Issues.single(const Unavailable(retryAfter: Duration(minutes: 5)))) : Checked.ok,
);
// #enddocregion available
