import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_test/cadence_test.dart';
import 'package:test/test.dart';

import 'fixtures/mk_archive_store.dart' as archive;
import 'fixtures/mk_note_store.dart';
import 'fixtures/note_store.dart';

/// The note that the fake stores find.
const milk = Note('nte_1', 'Milk');

/// The answer of the fake store to each [call].
Object? _answerOf(NoteStoreCall call) => switch (call) {
  FindByIdCall(:final id) when id == milk.id => const Pass<Note?>(milk),
  FindByIdCall() => const Pass<Note?>(null),
  ListCall() => const Pass([milk]),
  SaveCall(:final note) => Pass(note),
  DeleteCall() => Checked.ok,
  CountCall() => 1,
};

void main() {
  group('the generated Mk', () {
    test('gives the answers of the queue of each answer type, and records each call', () async {
      final store = MkNoteStore();
      store.mkNoteOrNull
        ..next(MkReply.pass(milk), condition: isA<FindByIdCall>().having((call) => call.id, 'id', 'nte_1'))
        ..next(MkReply.pass(null));
      store.mkInt.next(const MkReply.value(2));
      expect(await store.findById('nte_1'), isA<Pass<Note?>>().having((pass) => pass.value, 'value', milk));
      expect(await store.findById('nte_2'), isA<Pass<Note?>>().having((pass) => pass.value, 'value', isNull));
      expect(await store.count(), 2);
      expect(store, allAnswersUsed);
      final calls = store.mkNoteOrNull.takeAll().valueOrNull!;
      expect(calls.map((call) => '$call'), ['FindByIdCall(id: nte_1)', 'FindByIdCall(id: nte_2)']);
    });

    test('passes each argument and each default value into the call', () async {
      final store = MkNoteStore();
      store.mkListOfNote.next(MkReply.pass(const [milk]), count: null);
      await store.list(5, limit: 10);
      await store.list(0, limit: 1, title: 'M', archived: true);
      expect(store.mkListOfNote.takeAll().valueOrNull!.map((call) => '$call'), [
        'ListCall(offset: 5, limit: 10, title: null, archived: false)',
        'ListCall(offset: 0, limit: 1, title: M, archived: true)',
      ]);
    });

    test('counts the unused answers of all queues, and describes each queue', () async {
      final store = MkNoteStore();
      store.mkVoid.next(MkReply.pass(null));
      store.mkNote.next(MkReply.pass(milk));
      expect(store.unused, 2);
      expect(store, isNot(allAnswersUsed));
      expect(store.describe(), allOf(contains('NoteStore.mkVoid'), contains('NoteStore.mkNote')));
      await store.save(milk);
      expect(store.unused, 1);
    });

    test('a call with no answer gives a Fail and does not throw', () async {
      final store = MkNoteStore();
      expect(await store.delete('nte_1'), isA<Fail<void>>());
    });

    test('a store with one answer type has the queue mk', () async {
      final store = archive.MkArchiveStore();
      store.mk.next(MkReply.pass(null));
      expect(await store.delete('arc_1'), isA<Pass<void>>());
      expect(store.mk.take().valueOrNull, isA<archive.DeleteCall>());
    });

    test('a parameter with the name of a member does not hide the member', () async {
      final store = archive.MkArchiveStore();
      store.mk.next(MkReply.pass(null));
      expect(await store.restore('arc_1', answer: 'yes'), isA<Pass<void>>());
      expect(store.mk.take().valueOrNull, isA<archive.RestoreCall>());
      final fake = archive.FakeArchiveStore.handler((call) async => const Pass<void>(null));
      expect(await fake.restore('arc_1', answer: 'yes'), isA<Pass<void>>());
    });
  });

  group('the generated Fake', () {
    late List<NoteStoreCall> seen;
    late FakeNoteStore store;
    setUp(() {
      seen = [];
      store = FakeNoteStore.handler((call) async {
        seen.add(call);
        return _answerOf(call);
      });
    });

    test('gives the answer of the function to a find', () async {
      expect((await store.findById('nte_1')).valueOrNull, milk);
      expect((await store.findById('nte_9')).valueOrNull, isNull);
    });

    test('gives the answer of the function to the other methods', () async {
      expect((await store.list(0, limit: 1)).valueOrNull, [milk]);
      expect((await store.save(milk)).valueOrNull, milk);
      expect(await store.delete('nte_1'), isA<Pass<void>>());
      expect(await store.count(), 1);
    });

    test('gives each call to the function', () async {
      await store.findById('nte_1');
      await store.count();
      expect(seen, [isA<FindByIdCall>(), isA<CountCall>()]);
    });
  });
}
