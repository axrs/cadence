/// The samples of the guide to AWS Lambda.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';

import '../concepts/architecture.dart';

// #docregion bootstrap
/// Serves the notes on Lambda. `bin/bootstrap.dart` calls it with `LambdaRuntime.fromEnvironment()`.
///
/// The runtime calls `init` one time for each execution environment, and keeps the app while the environment is
/// warm. One function serves each route: API Gateway gives the route key, and the app uses it.
Future<Checked<void>> serveNotes(LambdaRuntime runtime) => runtime.serve(
  init: () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  dispatch: Dispatch.byRouteKeyOrPath(),
);
// #enddocregion bootstrap

// #docregion one-route
/// Serves one route in each function. The infrastructure gives each function `CADENCE_ROUTE`, for example
/// `GetNote`.
Future<Checked<void>> serveOneRoute(LambdaRuntime runtime, Map<String, String> environment) => runtime.serve(
  init: () async => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
  dispatch: Dispatch.byEnv('CADENCE_ROUTE', environment: environment),
);
// #enddocregion one-route
