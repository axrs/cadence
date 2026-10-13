import 'dart:io';

import 'package:cadence_cli/cadence_cli.dart';
import 'package:cadence_contract/cadence_contract.dart';
import 'package:test/test.dart';

import '../tool/bundle_templates.dart';

void main() {
  test('the bundle of the shelf template is current. Run tool/bundle_templates.dart to write it again', () {
    expect(
      File(bundlePath).readAsStringSync().replaceAll('\r\n', '\n'),
      bundleTemplate(Directory('template/shelf'), Directory('..')),
    );
  });

  test('renderTemplate fills in the names, and refuses a name that is not snake case', () {
    final files = renderTemplate(shelfTemplate, 'my_notes').valueOrNull!;
    expect(files.keys, containsAll(['.gitignore', 'my_notes_service/lib/build_my_notes_app.dart']));
    expect(files['my_notes_service/lib/build_my_notes_app.dart'], contains('buildMyNotesApp('));
    expect(files['my_notes_service/test/support/my_notes_app.dart'], contains('MkApp<MyNotesDeps> myNotesApp('));
    expect(files.values.join(), isNot(contains('__')));
    for (final name in ['MyNotes', 'my-notes', '1notes', 'notes_', '']) {
      expect(renderTemplate(shelfTemplate, name).issuesOrNull?.single.kind, isA<InvalidFormat>(), reason: name);
    }
  });
}
