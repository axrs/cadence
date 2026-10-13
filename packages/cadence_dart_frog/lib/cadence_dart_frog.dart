/// The dart_frog adapter for cadence.
///
/// Add `cadenceProvider` to the middleware of the routes. It builds the app one time, and provides it to each
/// request. In mode A, a file route sends its requests to some routes of the app with `cadenceFrog`. In mode B, the
/// catch-all route `routes/[...path].dart` sends each request to the app with `cadenceApp`. To run the jobs, the
/// outbox relay and a graceful stop, use a `CadenceHost`.
library;

export 'src/cadence_app.dart' show cadenceApp, dartFrogSource;
export 'src/cadence_frog.dart';
export 'src/cadence_host.dart';
export 'src/cadence_provider.dart';
