/// The cadence HTTP server: serve a cadence app straight from `dart:io`, with no web framework.
///
/// - [serveCadence] and [PortMode]: serve an app in worker processes under one supervisor, on one port or on one
///   port for each worker.
/// - [Supervisor] and [RestartBackoff]: start the worker processes, and start a worker again when it exits.
/// - [SupervisorProxy] and [ProxiedServerSocket]: the one public port of the supervisor, and the connections that it
///   copies to the workers with the address of the client.
/// - [ServerWorker]: one `dart:io` server that serves an app in the current process.
/// - [answerHttpRequest]: answers one `dart:io` request with an app.
/// - [fromHttpRequest] and [writeRawResponse]: the change of a `dart:io` request into a `RawRequest`, and of a
///   `RawResponse` into a `dart:io` response.
///
/// - [ClientIp]: where the address of the client comes from, for example the header of a proxy.
/// - [LogOutputs] and [FileTraceStore]: where the logs and the traces go.
///
/// The library exports all of `cadence_io`, and `AfterResponseQueue`, `JobWorkers`, `RelayOptions` and `RelayWorker`
/// of `cadence`. `cadence_shelf` and `cadence_relic` export the same names.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_server.dart';

export 'package:cadence/cadence.dart' show AfterResponseQueue, JobWorkers, RelayOptions, RelayWorker;
export 'package:cadence_io/cadence_io.dart';

export 'src/from_http_request.dart';
export 'src/proxied_socket.dart';
export 'src/serve_cadence.dart';
export 'src/server_worker.dart';
export 'src/supervisor.dart';
export 'src/supervisor_proxy.dart';
export 'src/write_raw_response.dart';
