/// Tests of the samples of the migration guide from shelf.
library;

import 'dart:convert';

import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/migration/shelf_after.dart';
import 'package:cadence_doc_samples/migration/shelf_before.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:test/test.dart';

void main() {
  final store = NoteStore({'nte_1': const Note('Buy milk')});
  final app = buildNotesApp((notes: store)).valueOrNull!;
  final handler = duringMove(app, oldHandler(store));

  Future<shelf.Response> send(String method, String path) =>
      Future.value(handler(shelf.Request(method, Uri.parse('http://localhost$path'))));

  test('the old service gives a note as JSON', () async {
    final response = await oldHandler(store)(shelf.Request('GET', Uri.parse('http://localhost/notes/nte_1')));
    expect(jsonDecode(await response.readAsString()), {'text': 'Buy milk'});
  });

  // #docregion test
  test('during the move, cadence serves the moved paths and the old handler serves the other paths', () async {
    final note = await send('GET', '/notes/nte_1');
    expect(note.statusCode, 200);
    expect(jsonDecode(await note.readAsString()), {'text': 'Buy milk'});

    final missing = await send('GET', '/notes/nte_9');
    expect(missing.statusCode, 404);
    expect(missing.headers['content-type'], startsWith('application/problem+json'));

    final health = await send('GET', '/health');
    expect(await health.readAsString(), 'ok');
  });
  // #enddocregion test

  test('cadence gives 405 with Allow for a method that the route does not accept', () async {
    final response = await send('DELETE', '/notes/nte_1');
    expect(response.statusCode, 405);
    expect(response.headers['allow'], contains('GET'));
  });
}
