/// The samples of the guide to AWS Lambda.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:treble/treble.dart' as treble;

import '../concepts/architecture.dart';
import '../guides/streaming.dart';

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

// #docregion stream
/// Serves the export of the notes behind a Function URL with the invoke mode `RESPONSE_STREAM`.
///
/// Each note goes to the client when the feed gives it. Thus the body can be larger than 6 MB.
Future<Checked<void>> serveExports(LambdaRuntime runtime, NoteFeed feed) => runtime.serve(
  init: () async => App.build<NoteFeed, NoteFeed>(
    routes: streamRoutes,
    root: feed,
    work: const UnitOfWork.none(reason: 'the export only reads'),
  ),
  invokeMode: InvokeMode.responseStream,
);
// #enddocregion stream

// #docregion deadline
/// Gives the time limits of a call to an other service: 10 seconds at most, and it ends 250 milliseconds before
/// the deadline of the invocation.
treble.Timeouts ratesTimeouts(RequestContext ctx) =>
    ctx.timeouts(policy: const treble.Timeouts(request: Duration(seconds: 10)));
// #enddocregion deadline
