import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/work.dart';
import 'package:test/test.dart';

/// A `PUT` of the note [id] with the [text].
RawRequest put(String id, String text) => RawRequest(
  method: HttpMethod.put,
  uri: Uri.parse('/notes/$id'),
  headers: Headers.of({'content-type': 'application/json', 'if-match': '*'}),
  body: RequestBody.bytes(utf8.encode(jsonEncode({'text': text}))),
  meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
);

void main() {
  late NotesDb db;
  late App<NotesDb, NoteTx> app;

  setUp(() {
    db = NotesDb()..texts['nte_1'] = 'Buy milk';
    app = buildNotesWorkApp(db).valueOrNull!;
  });

  test('a 204 commits the write, and the event goes out after the response', () async {
    final handled = await app.handle(put('nte_2', 'Call Sam'));
    expect(handled.response.status, 204);
    expect(db.texts, {'nte_1': 'Buy milk', 'nte_2': 'Call Sam'});
    expect(db.sent, isEmpty);
    await handled.afterResponse?.call();
    expect(db.sent, ['note nte_2 changed']);
  });

  test('a 409 rolls back the write, and drops the event', () async {
    final handled = await app.handle(put('nte_2', 'x' * 250));
    expect(handled.response.status, 409);
    await handled.afterResponse?.call();
    expect(db.texts, {'nte_1': 'Buy milk'});
    expect(db.sent, isEmpty);
  });
}
