/// The shelf adapter for cadence. Use it to serve a cadence app from a local server or a container.
library;

export 'package:cadence/cadence.dart' show AfterResponseQueue, JobWorkers, RelayOptions, RelayWorker;
export 'package:cadence_io/cadence_io.dart';

export 'src/client_ip.dart';
export 'src/from_shelf.dart';
export 'src/guarded_body.dart';
export 'src/handle_http_request.dart';
export 'src/serve_shelf.dart';
export 'src/to_shelf.dart';
