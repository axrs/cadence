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
  ListCall(this.offset, {required this.limit, required this.title});

  /// The argument `offset`.
  final int offset;

  /// The argument `limit`.
  final int limit;

  /// The argument `title`.
  final String? title;

  @override
  String toString() => 'ListCall(offset: $offset, limit: $limit, title: $title)';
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
