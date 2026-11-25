/// The shelf adapter for cadence. Use it to serve a cadence app from a local server or a container.
///
/// ## Serve an app
///
/// - [serveShelf]: builds the app, serves it, and stops on `SIGINT` or `SIGTERM` after the open requests. With
///   `jobs: true`, it also runs the job workers and the scheduler. With `relay:`, it also runs the outbox relay.
/// - [startShelf] and [CadenceShelfServer]: a running server, with its URI and [CadenceShelfServer.stop]. Use them in a
///   test or in a process that controls its own signals.
/// - [ClientIp]: where the address of the client comes from, for example the header of a proxy.
/// - [LogOutputs] and [FileTraceStore]: where the logs and the traces go.
///
/// ## Use shelf yourself
///
/// - [toShelf]: the app as a shelf `Handler`, to mount in a pipeline that you have.
/// - [fromShelf]: a shelf request as a cadence `RawRequest`.
/// - [handleHttpRequest]: answers one `HttpRequest` of `dart:io` with a shelf `Handler`. Use it in place of
///   `shelf_io.handleRequest`, which changes some headers.
///
/// The library exports all of `cadence_io`, and `AfterResponseQueue`, `JobWorkers`, `RelayOptions` and `RelayWorker`
/// of `cadence`. `cadence_relic` and `cadence_server` export the same names.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_shelf.dart';

export 'package:cadence/cadence.dart' show AfterResponseQueue, JobWorkers, RelayOptions, RelayWorker;
export 'package:cadence_io/cadence_io.dart';

export 'src/client_ip.dart';
export 'src/from_shelf.dart';
export 'src/handle_http_request.dart';
export 'src/serve_shelf.dart';
export 'src/to_shelf.dart';
