/// The parts of a cadence server that use `dart:io` and no web framework. Each server adapter uses them.
///
/// - [bindAddress], [bindServer], [bindPorts] and [serverUri]: the address that a server binds for a host, the bind,
///   and the URI of the server.
/// - [ClientIp]: the address of the client, and whether it used HTTPS. The default trusts no header.
/// - [configOrExit]: stops the start with each issue of a bad configuration.
/// - [LogOutputs]: the standard output, the standard error and a file, for the outputs of a `LogPolicy`.
/// - [DirectorySource]: the files of a folder, for `StaticFiles`. A link out of the folder gives no file.
/// - [FileTraceStore]: keeps the traces of requests as JSON files in a folder.
/// - [GuardedBody]: a request body that the server reads to the end, also if the handler stops before the end.
/// - [answerGuarded] and [writeHttpResponse]: the guarded path of each request through an app, and the write of a
///   response to `dart:io`.
/// - [buildForRuntime], [relayWorkerOf], [startRelayWorker], [writeRelayBatch] and [stopSignals]: the start and the
///   stop of a server, with [exitConfig], [defaultPort] and [defaultShutdownTimeout].
/// - [OpenRequests], [StopDeadline], [RunningServer], [stopOnSignal] and [serveUntilStopped]: the graceful stop of a
///   server.
/// - [jobWorkersOf] and [startJobWorkers]: the job workers of a server. [writeIssues] writes the issues for an
///   operator, and [isAdminPath] finds a path for the admin port.
/// - [newRequestId] and [headersOfHttpRequest]: the request id and the headers of a request.
/// - [TrackedServerSocket] and [WriteGuard]: close the connection of a client that does not read its response.
///
/// `cadence_shelf`, `cadence_relic` and `cadence_server` export each name again.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_io.dart';

export 'src/bind_address.dart';
export 'src/client_ip.dart';
export 'src/config_or_exit.dart';
export 'src/directory_source.dart';
export 'src/file_trace_store.dart';
export 'src/graceful_stop.dart';
export 'src/guarded_answer.dart';
export 'src/guarded_body.dart';
export 'src/limited_socket.dart' show RawConnection;
export 'src/log_outputs.dart';
export 'src/owner_only.dart';
export 'src/request_parts.dart';
export 'src/runtime_start.dart';
export 'src/served_sockets.dart';
export 'src/server_start.dart';
export 'src/server_timeouts.dart';
export 'src/tracked_server_socket.dart';
export 'src/write_guard.dart';
export 'src/write_http_response.dart';
