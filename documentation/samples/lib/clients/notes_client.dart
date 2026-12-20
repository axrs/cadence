/// The samples of the guide to the Dart client through `cadence_treble`.
library;

import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:treble/treble.dart' as treble;

import '../concepts/architecture.dart' show Note;
import 'notes_contracts.dart';
import 'notes_contracts.responses.g.dart';

// #docregion client
/// The kinds that each call can give: the kinds of cadence, and the kind that an interceptor of the server gives.
///
/// A call also knows the kinds that its endpoint declares.
final notesIssues = IssueCatalog.standard().withDomain([AppTooOld.info]);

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
  final result = await fetchNote(client, IncomingFetchNote(noteId));
  return switch (result) {
    treble.Ok(value: Answered(body: final Note note, :final meta)) => NoteLoaded(note, meta.etag),
    treble.Ok(value: ProblemResponse(status: 404)) => const NoteMissing(),
    treble.Ok(value: final response) => NoteFailed(response.meta.requestId),
    treble.Err(:final failure) => NoteOffline(retryable: failure.retryable),
  };
}
// #enddocregion read

// #docregion typed
/// Makes a note, and gives the issues of the form by their pointer, for example `/body/text`.
Future<Map<String, List<Issue>>> submitNote(CadenceClient client, String text) async {
  final result = await createNoteTyped(client, IncomingCreateNote(Note(text)));
  return switch (result) {
    treble.Ok(value: NoteCreated()) => const {},
    treble.Ok(value: CreateNoteProblem(:final problem)) => problem.issues.byField(),
    treble.Err() => {'': []},
  };
}
// #enddocregion typed

// #docregion messages
/// Gives the text that the form shows for the [issue]. The switch has a case for each issue that `createNote` declares.
String messageOf(CreateNoteIssue issue) => switch (issue) {
  CreateNoteTextTaken(kind: TextTaken(:final text)) => 'You already have the note "$text".',
  CreateNoteNotebookFull(kind: NotebookFull(:final limit)) => 'The notebook is full. Its limit is $limit notes.',
  CreateNoteOtherIssue(issue: Issue(kind: AppTooOld())) => 'Update the app to save notes.',
  CreateNoteOtherIssue(:final issue) => 'The server refused the note (${issue.code}).',
};

/// Saves a note, and gives the text to show at each field, by its pointer. If the map is empty, the note is saved.
///
/// The key of a text for the full form is the empty text.
Future<Map<String, String>> saveNote(CadenceClient client, String text) async {
  final result = await createNoteTyped(client, IncomingCreateNote(Note(text)));
  return switch (result) {
    treble.Ok(value: NoteCreated()) => const {},
    treble.Ok(value: CreateNoteProblem(:final issues)) => {
      for (final typed in issues) typed.issue.pointer ?? '': messageOf(typed),
    },
    treble.Err() => const {'': 'The server gave no answer. Try again.'},
  };
}
// #enddocregion messages

// #docregion kinds
/// Gives the text for the issues of a [problem] with no generated class. A switch on a kind needs a last case.
List<String> textsOf(ProblemResponse problem) => [
  for (final issue in problem.issues)
    switch (issue.kind) {
      TextTaken(:final text) => 'You already have the note "$text".',
      NotebookFull(:final limit) => 'The notebook is full. Its limit is $limit notes.',
      UnknownIssue(:final code) => 'The server refused the note ($code).',
      _ => 'The note is not correct.',
    },
];
// #enddocregion kinds
