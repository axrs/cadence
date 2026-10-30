/// The samples of the timeouts in the guide to security.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_shelf/cadence_shelf.dart';

import '../concepts/architecture.dart';
import 'security.dart';

/// The settings of a shared service.
abstract final class SharedService {
  // #docregion service
  /// The policy of a shared service. A request has 10 seconds, and the body can stop for 5 seconds. One write of the
  /// response can wait 10 seconds for the client.
  static const security = SecurityPolicy.strict(
    limits: RequestLimits.standard(
      timeouts: Timeouts(
        request: Duration(seconds: 10),
        bodyIdle: Duration(seconds: 5),
        write: Duration(seconds: 10),
      ),
    ),
  );
  // #enddocregion service

  // #docregion endpoint
  /// `POST /notes/import`. An import is large and can come from a slow network, so it has more time than the
  /// service. The `write` time is `null`, so the endpoint uses the time of the service.
  static const importNotes = Endpoint.post(
    '/notes/import',
    name: 'ImportNotes',
    incoming: IncomingAddNote.contract,
    authentication: .none,
    idempotency: Idempotency.notApplicable(reason: 'the import replaces the notes'),
    maxBodyBytes: 10 * 1024 * 1024,
    timeouts: Timeouts(request: Duration(minutes: 2), bodyIdle: Duration(seconds: 30)),
    responses: {200: ResponseSpec.of(Note.contract)},
  );
  // #enddocregion endpoint
}

// #docregion server
/// Serves the app that [build] makes. A kept-alive connection closes after 75 seconds with no request. This time is
/// longer than the idle time of the load balancer, 60 seconds.
Future<void> serveWithTimeouts<R, D>(Future<Checked<App<R, D>>> Function() build) =>
    serveShelf(build, timeouts: const ServerTimeouts(idle: Duration(seconds: 75)));
// #enddocregion server
