import 'dart:io';

import 'package:cadence_test_gen/builder.dart';
import 'package:test/test.dart';

import 'fixtures/mk_note_store.dart';
import 'fixtures/note_store.dart';
import 'support/resolve.dart';

void main() {
  test('the part file is the same as the output of the generator', () async {
    final generated = generateMk(
      await resolveLibrary('test/fixtures/mk_note_store.dart'),
      partOf: 'mk_note_store.dart',
    );
    expect(generated.errors, isEmpty);
    expect(
      generated.source,
      File('test/fixtures/mk_note_store.mk.g.dart').readAsStringSync().replaceAll('\r\n', '\n'),
      reason: 'Run `dart run build_runner build` in cadence_test_gen.',
    );
  });

  test('a source that does not parse gives an error and no source, and does not throw', () async {
    // A quote in the file name ends the text of `part of` too early.
    final generated = generateMk(await resolveLibrary('test/fixtures/mk_note_store.dart'), partOf: "it's.dart");
    expect(generated.source, isNull);
    expect(generated.errors, orderedEquals([startsWith('The generated source does not parse: ')]));
  });

  test('a library with no @Mk gives no source and no error', () async {
    final generated = generateMk(await resolveLibrary('test/fixtures/note_store.dart'), partOf: 'note_store.dart');
    expect(generated.source, isNull);
    expect(generated.errors, isEmpty);
  });

  test('the generator reports each problem of each interface, and writes no source', () async {
    final generated = generateMk(
      await resolveLibrary('test/invalid/invalid_interfaces.dart'),
      partOf: 'invalid_interfaces.dart',
    );
    expect(generated.source, isNull);
    expect(generated.errors, [
      'Bad.size: a getter is not supported. Use a method.',
      'Bad.now: the method must give a `Future`.',
      'Bad.read: a generic method is not supported.',
      'Bad.describe: the name is a member of the test classes. Use a different name.',
      'Empty: the interface has no method that gives a `Future`.',
      'ArchiveStore.delete: NoteStore also has a method `delete`. Put the two interfaces in two libraries.',
    ]);
  });

  test('each call keeps its arguments, and is a call of its interface', () {
    const note = Note('nte_1', 'Milk');
    final calls = <NoteStoreCall>[
      FindByIdCall('nte_1'),
      ListCall(0, limit: 10, title: null, archived: false),
      SaveCall(note),
      DeleteCall('nte_1'),
      CountCall(),
    ];
    expect(calls.map((call) => '$call'), [
      'FindByIdCall(id: nte_1)',
      'ListCall(offset: 0, limit: 10, title: null, archived: false)',
      'SaveCall(note: Note(nte_1))',
      'DeleteCall(id: nte_1)',
      'CountCall()',
    ]);
    final list = calls[1] as ListCall;
    expect((list.offset, list.limit, list.title), (0, 10, null));
  });
}
