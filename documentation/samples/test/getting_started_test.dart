import 'package:cadence_doc_samples/getting_started/add_endpoint.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

/// Makes the test app, as the fixture of the project does.
MkApp<MyNotesDeps> myNotesApp() => MkApp(
  routes: const [CreateNoteHandler.route],
  deps: MyNotesDeps(notes: InMemoryNoteStore()),
);

// #docregion test
void main() {
  test('201 with the note and its Location', () async {
    final response = await myNotesApp().send(
      MkRequest.post('/notes', data: {'title': 'Milk', 'text': 'Buy milk.'}),
    );
    expect(response, allOf(hasStatus(201), hasHeader('location', ['/notes/nte_1'])));
    expect(response.data, {'id': 'nte_1', 'title': 'Milk', 'text': 'Buy milk.'});
  });

  test('422 with each issue of the body', () async {
    final response = await myNotesApp().send(MkRequest.post('/notes', data: {'title': ''}));
    expect(response, hasStatus(422));
    expect(response, hasIssue(pointer: '/body/title'));
    expect(response, hasIssue(pointer: '/body/text'));
  });
}
// #enddocregion test
