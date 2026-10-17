import 'dart:convert';

import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:test/test.dart';

void main() {
  final app = buildNotesApp((notes: NoteStore({'nte_1': const Note('Buy milk')}))).valueOrNull!;

  test('the app gives the note, and 404 for a note that does not exist', () async {
    final found = await getNoteOf(app, 'nte_1');
    expect(found.status, 200);
    expect(jsonDecode(utf8.decode(found.body.bytes!)), {'text': 'Buy milk'});
    expect((await getNoteOf(app, 'nte_2')).status, 404);
  });
}
