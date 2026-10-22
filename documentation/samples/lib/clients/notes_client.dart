/// The samples of the guide to the Dart client through `cadence_treble`.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:treble/treble.dart' as treble;

import '../concepts/architecture.dart' show Note;
import 'notes_contracts.dart';

// #docregion client
/// The kinds of the issues that the client reads back: the kinds of cadence and the kinds of the notes.
final notesIssues = IssueCatalog.standard().withDomain([TextTaken.info]);

/// The client of the notes API at [base]. The [wire] sends the requests, for example a wire of treble.
CadenceClient notesClient(Uri base, treble.Wire wire) => CadenceClient(
  api: treble.Api(base: base, wire: wire),
  issues: notesIssues,
);
// #enddocregion client

// #docregion read
/// What the screen of one note shows.
sealed class NoteView {
  /// Makes a view.
  const NoteView();
}

/// The note, with its `ETag` for the next request.
final class NoteLoaded extends NoteView {
  /// Makes the view of the [note].
  const NoteLoaded(this.note, this.etag);

  /// The note.
  final Note note;

  /// The `ETag` of the note, or `null`.
  final String? etag;
}

/// The note does not exist.
final class NoteMissing extends NoteView {
  /// Makes the view.
  const NoteMissing();
}

/// The server failed. The [reference] is the request id to give to support.
final class NoteFailed extends NoteView {
  /// Makes the view with the [reference].
  const NoteFailed(this.reference);

  /// The request id, or `null`.
  final String? reference;
}

/// The client got no answer that it can use, after the retries.
final class NoteOffline extends NoteView {
  /// Makes the view.
  const NoteOffline({required this.retryable});

  /// Whether a new attempt can succeed.
  final bool retryable;
}

/// Reads the note [noteId]. Each outcome is a value: the call never throws.
Future<NoteView> loadNote(CadenceClient client, String noteId) async {
  final result = await fetchNote.call(client, IncomingFetchNote(noteId));
  return switch (result) {
    treble.Ok(value: Answered(body: final Note note, :final meta)) => NoteLoaded(note, meta.etag),
    treble.Ok(value: ProblemResponse(status: 404)) => const NoteMissing(),
    treble.Ok(value: final response) => NoteFailed(response.meta.requestId),
    treble.Err(:final failure) => NoteOffline(retryable: failure.retryable),
  };
}
// #enddocregion read

// #docregion typed
/// The result of a new note: one class for each documented status, and one for the problems.
sealed class CreateNoteResult {
  /// Makes a result.
  const CreateNoteResult();
}

/// `201`: the server made the note at [location].
final class NoteCreated extends CreateNoteResult {
  /// Makes the result.
  const NoteCreated(this.note, this.location);

  /// The new note.
  final Note note;

  /// The URL of the new note.
  final Uri location;
}

/// A status of 400 or more.
final class CreateNoteProblem extends CreateNoteResult {
  /// Makes the result.
  const CreateNoteProblem(this.problem);

  /// The problem, with its status and its issues.
  final ProblemResponse problem;
}

/// The typed call: the generator writes this for each endpoint, or you write it.
final createNoteTyped = createNote.typed<CreateNoteResult>(
  on: {201: (body, meta) => meta.location == null ? null : NoteCreated(body! as Note, meta.location!)},
  problem: CreateNoteProblem.new,
);

/// Makes a note, and gives the issues of the form by their pointer, for example `/body/text`.
Future<Map<String, List<Issue>>> submitNote(CadenceClient client, String text) async {
  final result = await createNoteTyped.call(client, IncomingCreateNote(Note(text)));
  return switch (result) {
    treble.Ok(value: NoteCreated()) => const {},
    treble.Ok(value: CreateNoteProblem(:final problem)) => problem.issues.byField(),
    treble.Err() => {'': []},
  };
}
// #enddocregion typed
