import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/front_page/hello_notes.dart';
import 'package:test/test.dart';

/// A `GET` of [path].
RawRequest get(String path) => RawRequest(
  method: HttpMethod.get,
  uri: Uri.parse(path),
  headers: Headers.of({'accept': 'application/json'}),
  body: RequestBody.empty(),
  meta: const RequestMeta(requestId: 'req_1', source: 'test'),
);

void main() {
  final app = buildApp({'nte_1': const Note('Buy milk')}).valueOrNull!;

  test(
    'the app of the front page gives the note, and 404 for a note that does not exist or a path with no route',
    () async {
      final found = await app.call(get('/notes/nte_1'));
      expect(found.status, 200);
      expect(jsonDecode(utf8.decode(found.body.bytes!)), {'text': 'Buy milk'});
      final missing = await app.call(get('/notes/nte_9'));
      expect(missing.status, 404);
      expect((jsonDecode(utf8.decode(missing.body.bytes!)) as Map)['title'], 'The resource was not found');
      expect((await app.call(get('/notes'))).status, 404);
    },
  );
}
