/// A shelf service before the move to cadence, for the migration guide from shelf.
library;

import 'dart:convert';
import 'dart:io';

import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;

import '../concepts/architecture.dart';

// #docregion handler
/// The handler of the old service. It matches each path, checks the method, and makes each error itself.
shelf.Handler oldHandler(NoteStore store) => (request) {
  const json = {'content-type': 'application/json'};
  switch (request.url.pathSegments) {
    case ['notes', final noteId]:
      if (request.method != 'GET') return shelf.Response(405);
      final note = store.notes[noteId];
      if (note == null) return shelf.Response.notFound(jsonEncode({'error': 'not found'}), headers: json);
      return shelf.Response.ok(jsonEncode({'text': note.text}), headers: json);
    case ['health']:
      return shelf.Response.ok('ok');
    default:
      return shelf.Response.notFound('not found');
  }
};
// #enddocregion handler

// #docregion serve
/// Starts the old service with `shelf_io`.
Future<HttpServer> serveOld(NoteStore store, int port) => shelf_io.serve(
  const shelf.Pipeline().addMiddleware(shelf.logRequests()).addHandler(oldHandler(store)),
  'localhost',
  port,
);
// #enddocregion serve
