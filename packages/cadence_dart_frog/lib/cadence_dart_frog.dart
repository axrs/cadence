/// The dart_frog adapter for cadence.
///
/// Add `cadenceProvider` to the middleware of the routes. It builds the app one time, and provides it to each
/// request. In mode B, the catch-all route `routes/[...path].dart` sends each request to the app with `cadenceApp`.
library;

export 'src/cadence_app.dart';
export 'src/cadence_provider.dart';
