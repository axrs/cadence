/// The cadence HTTP server: serve a cadence app straight from `dart:io`, with no web framework.
///
/// - [ServerWorker]: one `dart:io` server that serves an app in the current process.
/// - [answerHttpRequest]: answers one `dart:io` request with an app.
/// - [fromHttpRequest] and [writeRawResponse]: the change of a `dart:io` request into a `RawRequest`, and of a
///   `RawResponse` into a `dart:io` response.
///
/// For the address of the client, import `package:cadence_io/cadence_io.dart`, which has `ClientIp`.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_server.dart';

export 'src/from_http_request.dart';
export 'src/server_worker.dart';
export 'src/write_raw_response.dart';
