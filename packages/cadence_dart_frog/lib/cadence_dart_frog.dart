/// The dart_frog adapter for cadence.
///
/// - [CadenceHost]: builds the app before the server opens, provides it to each request, runs the jobs and the
///   outbox relay, and stops on `SIGTERM`.
/// - [cadenceProvider]: a middleware that builds the app one time and provides it to each request.
/// - [cadenceFrog]: mode A. A file route sends its requests to some routes of the app.
/// - [cadenceApp]: mode B. The catch-all route `routes/[...path].dart` sends each request to the app.
/// - [ProvidedApp]: the app that a request reads when the types of the app are not known.
///
/// `cadence` and `dart_frog` both have a `RequestContext`. In a file that imports both, hide one of them.
library;

// The library imports itself, so that the references in the comment above can name the exported types.
import 'cadence_dart_frog.dart';

export 'src/cadence_app.dart' show cadenceApp, dartFrogSource;
export 'src/cadence_frog.dart';
export 'src/cadence_host.dart';
export 'src/cadence_provider.dart';
