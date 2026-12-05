import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/handlers.dart';
import 'package:test/test.dart';

/// A `PUT` of the note [id] with the text `Buy bread`, and the header `If-Match` if [ifMatch] is not `null`.
RawRequest put(String id, {String? ifMatch}) => RawRequest(
  method: HttpMethod.put,
  uri: Uri.parse('/notes/$id'),
  headers: Headers.of({'accept': 'application/json', 'content-type': 'application/json', 'if-match': ?ifMatch}),
  body: RequestBody.bytes(utf8.encode(jsonEncode({'text': 'Buy bread'}))),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  late NoteRows notes;
  late SimpleApp<NoteRows> app;

  setUp(() {
    notes = {
      'nte_1': const StoredNote(id: 'nte_1', text: 'Buy milk', tags: [], version: 3),
      'nte_2': const StoredNote(id: 'nte_2', text: 'Call Sam', tags: [], locked: true),
    };
    app = buildPutNoteApp(notes).valueOrNull!;
  });

  /// The status and the terminal node of [request].
  Future<(int, String)> send(RawRequest request) async {
    final handled = await app.handle(request);
    return (handled.response.status, handled.trace.terminalNode.wireName);
  }

  test('the current ETag gives 200 with the next ETag, and the store has the change', () async {
    final handled = await app.handle(put('nte_1', ifMatch: '"nte_1.3"'));
    expect(handled.response.status, 200);
    expect(handled.response.headers.first('etag'), '"nte_1.4"');
    expect(jsonDecode(utf8.decode(handled.response.body.bytes!)), {
      'id': 'nte_1',
      'text': 'Buy bread',
      'tags': <Object?>[],
    });
    expect((notes['nte_1']!.text, notes['nte_1']!.version), ('Buy bread', 4));
  });

  test('each refusal comes from its own node, and the store does not change', () async {
    expect(await send(put('nte_1')), (428, 'is_precondition_required'));
    expect(await send(put('nte_1', ifMatch: '"nte_1.2"')), (412, 'has_if_match'));
    expect(await send(put('nte_9', ifMatch: '"nte_9.1"')), (404, 'missing'));
    expect(await send(put('nte_2', ifMatch: '"nte_2.1"')), (409, 'is_forbidden'));
    expect(notes['nte_1']!.version, 3);
  });

  test('the route of a function deletes the note, and gives 404 for a note that is not there', () async {
    RawRequest delete(String id) => RawRequest(
      method: HttpMethod.delete,
      uri: Uri.parse('/notes/$id'),
      headers: Headers.of({'accept': 'application/json'}),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
    );
    expect((await send(delete('nte_1'))).$1, 204);
    expect(notes.keys, ['nte_2']);
    expect((await send(delete('nte_9'))).$1, 404);
  });
}
