import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/guides/messages.dart';
import 'package:test/test.dart';

/// Gets the note [id] with the [language], and gives the status, the title and the message of the issue.
Future<(int, Object?, Object?)> getNote(SimpleApp<NotesDeps> app, String id, String language) async {
  final response = (await app.handle(
    RawRequest(
      method: HttpMethod.get,
      uri: Uri.parse('/notes/$id'),
      headers: Headers.of({'accept-language': language}),
      body: RequestBody.empty(),
      meta: const RequestMeta(requestId: RequestId('req_1'), source: 'test'),
    ),
  )).response;
  final problem = jsonDecode(utf8.decode(response.body.bytes!)) as Map<String, Object?>;
  final issue = (problem['issues']! as List<Object?>).single! as Map<String, Object?>;
  return (response.status, problem['title'], issue['message']);
}

void main() {
  late SimpleApp<NotesDeps> app;
  setUpAll(() async {
    app = (await buildTranslatedNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')})))).valueOrNull!;
  });

  test('the English file changes the text of a message', () async {
    expect(await getNote(app, 'nte_9', 'en'), (404, 'The resource was not found', 'There is no note with this id'));
  });

  test('the German file gives the messages for Accept-Language: de', () async {
    expect(await getNote(app, 'nte_9', 'de'), (404, 'Die Ressource wurde nicht gefunden', 'Die note gibt es nicht'));
  });

  test('a language with no file uses the base file', () async {
    expect(await getNote(app, 'nte_9', 'fr'), (404, 'The resource was not found', 'There is no note with this id'));
  });
}
