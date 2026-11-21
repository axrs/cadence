/// The relic adapter for cadence. Use it to serve a cadence app with relic.
///
/// ## Serve an app
///
/// - [serveRelic]: builds the app, serves it, and stops on `SIGINT` or `SIGTERM` after the open requests.
/// - [startRelic] and [CadenceRelicServer]: a running server with no signals, for tests.
/// - [ClientIp]: where the address of the client comes from, for example the header of a proxy.
/// - [LogOutputs] and [FileTraceStore]: where the logs and the traces go.
///
/// ## Use relic yourself
///
/// - [cadenceHandler]: the app as a relic `Handler`.
/// - [CadenceRelicApp.mountCadence]: adds the app under a path of a `RelicApp`.
/// - [fromRelic] and [toRelicResponse]: change a relic request into a `RawRequest`, and a `RawResponse` into a relic
///   response.
///
/// The library exports all of `cadence_io`, and `AfterResponseQueue`, `JobWorkers`, `RelayOptions` and `RelayWorker`
/// of `cadence`. `cadence_shelf` and `cadence_server` export the same names.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_relic.dart';

export 'package:cadence/cadence.dart' show AfterResponseQueue, JobWorkers, RelayOptions, RelayWorker;
export 'package:cadence_io/cadence_io.dart';

export 'src/from_relic.dart';
export 'src/serve_relic.dart';
export 'src/to_relic.dart';
