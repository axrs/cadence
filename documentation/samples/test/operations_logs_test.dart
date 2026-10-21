import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_doc_samples/concepts/architecture.dart';
import 'package:cadence_doc_samples/operations/logs.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

void main() {
  late List<String> collector;
  late List<String> person;
  late MkApp<NotesDeps> app;

  setUp(() {
    collector = [];
    person = [];
    app = MkApp(
      routes: loggedRoutes,
      dependencies: (notes: NoteStore({'nte_1': Note('Buy milk ${'and bread ' * 30}')})),
      work: const UnitOfWork.none(reason: 'the notes are in memory'),
      observability: observabilityOf(collector: collector.add, person: person.add),
    );
  });

  // #docregion test
  test('each line has the fields of the request, then a summary line', () async {
    await app.send(MkRequest.get('/notes/nte_1'));
    final lines = [for (final line in collector) jsonDecode(line) as Map<String, Object?>];
    expect(lines.first, allOf(containsPair('message', 'note.read'), containsPair('noteId', 'nte_1')));
    expect(lines.first, allOf(containsPair('requestId', 'req_1'), containsPair('endpoint', 'GetNote')));
    expect(lines.last, allOf(containsPair('status', 200), containsPair('message', '200 at to_content')));
    expect(person, isEmpty); // Nothing at `warn` or more.
  });

  test('a 404 is not routine, so the person gets the summary line too', () async {
    await app.send(MkRequest.get('/notes/nte_9'));
    expect(person.single, contains('404'));
  });
  // #enddocregion test

  test('the redaction cuts each long text, and keeps the length', () {
    expect(const Redaction.standard(maxValueLength: 10).text('a' * 30), 'aaaaaaaaaa… (30 characters)');
  });

  test('the server writes the warnings to the file that the operator chooses', () {
    final dir = Directory.systemTemp.createTempSync('logs_guide_');
    addTearDown(() => dir.deleteSync(recursive: true));
    expect(serverObservability({'NOTES_WARN_LOG': '${dir.path}/warn.log'}), isPass());
  });
}
