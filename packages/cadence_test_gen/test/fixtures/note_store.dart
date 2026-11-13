// An interface for the tests of the generator, in the style of a store of an app.
import 'package:cadence_contract/cadence_contract.dart';

/// A note.
final class Note {
  /// Makes the note.
  const Note(this.id, this.title);

  /// The id.
  final String id;

  /// The title.
  final String title;

  @override
  String toString() => 'Note($id)';
}

/// The notes of an app.
abstract interface class NoteStore {
  /// Gives the note [id], or `null`.
  Future<Checked<Note?>> findById(String id);

  /// Gives the notes, from [offset], and at most [limit] notes. If [archived] is `true`, gives the archived notes.
  Future<Checked<List<Note>>> list(int offset, {required int limit, String? title, bool archived = false});

  /// Keeps the [note].
  Future<Checked<Note>> save(Note note);

  /// Deletes the note [id].
  Future<Checked<void>> delete(String id);

  /// Gives the number of notes.
  Future<int> count();
}

/// A store with an other method of the same name.
abstract interface class ArchiveStore {
  /// Deletes the archive [id].
  Future<Checked<void>> delete(String id);

  /// Restores the archive [mk]. The names of the parameters are the names of members of the test classes.
  Future<Checked<void>> restore(String mk, {String? answer});
}
