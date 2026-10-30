/// The relic adapter for cadence. Use it to serve a cadence app with relic.
///
/// ## Serve an app
///
/// - [serveRelic]: builds the app, serves it, and stops on `SIGINT` or `SIGTERM` after the open requests.
/// - [startRelic] and [RelicCadenceServer]: a running server with no signals, for tests.
///
/// ## Use relic yourself
///
/// - [cadenceHandler]: the app as a relic `Handler`.
/// - [CadenceRelicApp.mountCadence]: adds the app under a path of a `RelicApp`.
/// - [fromRelic] and [toRelicResponse]: change a relic request into a `RawRequest`, and a `RawResponse` into a relic
///   response.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_relic.dart';

export 'package:cadence_io/cadence_io.dart' show ServerTimeouts, TrackedServerSocket, WriteGuard;

export 'src/from_relic.dart';
export 'src/serve_relic.dart';
export 'src/to_relic.dart';
