/// The samples of the guide to AWS Lambda.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_aws/cadence_aws.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_lambda/cadence_lambda.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:treble/treble.dart' as treble;

import '../concepts/architecture.dart';
import '../guides/streaming.dart';
import '../guides/websockets.dart';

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
  invokeMode: .responseStream,
);
// #enddocregion stream

// #docregion deadline
/// Gives the time limits of a call to another service: 10 seconds at most, and it ends 250 milliseconds before
/// the deadline of the invocation.
treble.Timeouts ratesTimeouts(RequestContext ctx) =>
    ctx.timeouts(policy: const treble.Timeouts(request: Duration(seconds: 10)));
// #enddocregion deadline

// #docregion sockets
/// Serves the chat socket behind an API Gateway WebSocket API. The function gets `$connect`, each message and
/// `$disconnect`.
Future<Checked<void>> serveChat(LambdaRuntime runtime, Checked<Sockets> sockets) =>
    runtime.serve(init: () async => sockets.andThen(chatAppWith));

/// Gives the sockets of the chat on Lambda. Each event can run in another execution environment, so the
/// connections are in DynamoDB, in the table that the templates give in `CADENCE_CONNECTIONS_TABLE`. The messages go
/// out with `PostToConnection`.
Checked<Sockets> lambdaSockets(Map<String, String> environment) =>
    DynamoDbClient.fromEnvironment(environment: environment).andThen((client) {
      final table = environment['CADENCE_CONNECTIONS_TABLE'] ?? 'cadence_connections';
      final store = DynamoConnectionStore(client: client, table: table);
      return ApiGatewaySockets.fromEnvironment(
        store: store,
        environment: environment,
      ).map((sender) => Sockets(store: store, sender: sender));
    });
// #enddocregion sockets
