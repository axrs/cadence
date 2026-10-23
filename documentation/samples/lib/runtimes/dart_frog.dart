/// The samples of the guide to dart_frog.
library;

import 'dart:io';

import 'package:cadence_dart_frog/cadence_dart_frog.dart';
import 'package:dart_frog/dart_frog.dart';

import '../concepts/architecture.dart';

// #docregion host
/// `lib/host.dart`: the app of the service on dart_frog. Give `jobs: true` when the app has jobs.
final notesHost = CadenceHost<NotesDeps, NotesDeps>(
  () => buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))),
);

/// `routes/_middleware.dart`: gives the app to each request.
Handler hostMiddleware(Handler handler) => handler.use(notesHost.provider);

/// `main.dart`: builds the app before the server opens, and stops the workers on `SIGTERM`.
Future<HttpServer> run(Handler handler, InternetAddress ip, int port) => notesHost.run(handler, ip, port);
// #enddocregion host
