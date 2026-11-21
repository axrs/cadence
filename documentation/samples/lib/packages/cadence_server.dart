/// The samples of the README of `cadence_server` and of its example.
library;

import 'dart:async';
import 'dart:io';

import 'package:cadence/cadence.dart' show SimpleApp;
import 'package:cadence_server/cadence_server.dart';

import '../concepts/architecture.dart';

/// Starts one worker with the [app].
Future<ServerWorker> startOneWorker(SimpleApp<NotesDeps> app) async {
  // #docregion worker
  final worker = (await ServerWorker.start(app, port: 8080)).valueOrNull!;
  print('Listening on ${worker.url}');
  // #enddocregion worker
  return worker;
}

/// Answers the requests of your own `dart:io` server with the [app].
Future<void> answerOwnServer(SimpleApp<NotesDeps> app) async {
  // #docregion own-server
  final server = await HttpServer.bind('localhost', 8080);
  final queue = AfterResponseQueue();
  await for (final request in server) {
    unawaited(answerHttpRequest(request, app, afterResponse: queue));
  }
  // #enddocregion own-server
}
