// GENERATED CODE. Do not change this file. Run build_runner to write it again.

part of 'mk_note_store.dart';

/// A call to a [NoteStore].
sealed class NoteStoreCall {}

/// A call of [NoteStore.findById].
final class FindByIdCall extends NoteStoreCall {
  /// Makes the call with the arguments of the method.
  FindByIdCall(this.id);

  /// The argument `id`.
  final String id;

  @override
  String toString() => 'FindByIdCall(id: $id)';
}

/// A call of [NoteStore.list].
final class ListCall extends NoteStoreCall {
  /// Makes the call with the arguments of the method.
  ListCall(this.offset, {required this.limit, required this.title, required this.archived});

  /// The argument `offset`.
  final int offset;

  /// The argument `limit`.
  final int limit;

  /// The argument `title`.
  final String? title;

  /// The argument `archived`.
  final bool archived;

  @override
  String toString() => 'ListCall(offset: $offset, limit: $limit, title: $title, archived: $archived)';
}

/// A call of [NoteStore.save].
final class SaveCall extends NoteStoreCall {
  /// Makes the call with the arguments of the method.
  SaveCall(this.note);

  /// The argument `note`.
  final Note note;

  @override
  String toString() => 'SaveCall(note: $note)';
}

/// A call of [NoteStore.delete].
final class DeleteCall extends NoteStoreCall {
  /// Makes the call with the arguments of the method.
  DeleteCall(this.id);

  /// The argument `id`.
  final String id;

  @override
  String toString() => 'DeleteCall(id: $id)';
}

/// A call of [NoteStore.count].
final class CountCall extends NoteStoreCall {
  /// Makes the call with the arguments of the method.
  CountCall();

  @override
  String toString() => 'CountCall()';
}

/// A [NoteStore] that gives the answers of its queues, and records each call.
final class MkNoteStore implements NoteStore {
  /// The answers and the calls of the methods that give `Checked<Note?>`: `findById`.
  final mkNoteOrNull = MkQueue<NoteStoreCall, Checked<Note?>>(name: 'NoteStore.mkNoteOrNull');

  /// The answers and the calls of the methods that give `Checked<List<Note>>`: `list`.
  final mkListOfNote = MkQueue<NoteStoreCall, Checked<List<Note>>>(name: 'NoteStore.mkListOfNote');

  /// The answers and the calls of the methods that give `Checked<Note>`: `save`.
  final mkNote = MkQueue<NoteStoreCall, Checked<Note>>(name: 'NoteStore.mkNote');

  /// The answers and the calls of the methods that give `Checked<void>`: `delete`.
  final mkVoid = MkQueue<NoteStoreCall, Checked<void>>(name: 'NoteStore.mkVoid');

  /// The answers and the calls of the methods that give `int`: `count`.
  final mkInt = MkQueue<NoteStoreCall, int>(name: 'NoteStore.mkInt');

  /// The number of answers of all queues that no call used.
  int get unused => mkNoteOrNull.unused + mkListOfNote.unused + mkNote.unused + mkVoid.unused + mkInt.unused;

  /// The report of all queues: each answer and each call.
  String describe() => [
    mkNoteOrNull.describe(),
    mkListOfNote.describe(),
    mkNote.describe(),
    mkVoid.describe(),
    mkInt.describe(),
  ].join('\n');

  @override
  Future<Checked<Note?>> findById(String id) => mkNoteOrNull.reply(FindByIdCall(id));

  @override
  Future<Checked<List<Note>>> list(int offset, {required int limit, String? title, bool archived = false}) =>
      mkListOfNote.reply(ListCall(offset, limit: limit, title: title, archived: archived));

  @override
  Future<Checked<Note>> save(Note note) => mkNote.reply(SaveCall(note));

  @override
  Future<Checked<void>> delete(String id) => mkVoid.reply(DeleteCall(id));

  @override
  Future<int> count() => mkInt.reply(CountCall());
}

/// A [NoteStore] that gives each call to the function [answer], and records nothing.
final class FakeNoteStore implements NoteStore {
  /// Makes the fake. The [answer] function gives the answer of each call. The answer must have the
  /// type that the method gives in its `Future`.
  FakeNoteStore.handler(this.answer);

  /// Gives the answer of each call.
  final Future<Object?> Function(NoteStoreCall call) answer;

  @override
  Future<Checked<Note?>> findById(String id) async => (await answer(FindByIdCall(id))) as Checked<Note?>;

  @override
  Future<Checked<List<Note>>> list(int offset, {required int limit, String? title, bool archived = false}) async =>
      (await answer(ListCall(offset, limit: limit, title: title, archived: archived))) as Checked<List<Note>>;

  @override
  Future<Checked<Note>> save(Note note) async => (await answer(SaveCall(note))) as Checked<Note>;

  @override
  Future<Checked<void>> delete(String id) async => (await answer(DeleteCall(id))) as Checked<void>;

  @override
  Future<int> count() async => (await answer(CountCall())) as int;
}
