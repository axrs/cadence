import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/clients/openapi.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  // #docregion test
  final app = MkApp<NotesDeps>(
    routes: routesWithOpenApi(),
    dependencies: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
  );

  test('the app serves its OpenAPI document, with an ETag', () async {
    final res = await app.send(MkRequest.get('/openapi.json'));
    expect(res, hasStatus(200));
    expect(res.data, containsPair('openapi', '3.1.0'));
    expect((res.data as Map?)?['paths'], contains('/notes/{noteId}'));

    final etag = res.headers.first('etag')!;
    expect(await app.send(MkRequest.get('/openapi.json').header('if-none-match', etag)), hasStatus(304));
  });

  test('a note has a JSON Schema with no other properties', () {
    expect(noteSchema(), {
      r'$schema': 'https://json-schema.org/draft/2020-12/schema',
      'title': 'Note',
      'type': 'object',
      'properties': {
        'text': {'type': 'string'},
      },
      'required': ['text'],
      'additionalProperties': false,
    });
  });
  // #enddocregion test

  test('the app serves a page that shows the document in a browser', () async {
    final res = await app.send(MkRequest.get('/openapi').header('accept', 'text/html'));
    expect(res, hasStatus(200));
    expect(res.response.body.contentType, 'text/html; charset=utf-8');
    expect(await app.send(MkRequest.get('/openapi/viewer.js').header('accept', '*/*')), hasStatus(200));
  });
}
