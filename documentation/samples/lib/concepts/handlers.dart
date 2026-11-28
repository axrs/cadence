/// The samples of the page about endpoints, routes and handlers.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'checked.dart';
import 'contracts.dart';

// #docregion endpoint
/// `PUT /notes/:noteId`: replaces the text and the tags of a note.
///
/// A `PUT` needs `If-Match` by default, so two clients cannot overwrite the change of the other client.
const putNote = Endpoint<IncomingPutNote>.put(
  '/notes/:noteId',
  name: 'PutNote',
  incoming: IncomingPutNote.contract,
  responses: {200: ResponseSpec.of(OutgoingNote.contract)},
  issues: {NotFound.info, NoteLocked.info},
  authentication: .none,
  description: 'Replaces the text and the tags of a note.',
);
// #enddocregion endpoint

/// A note that the store keeps, with its version.
final class StoredNote {
  /// Makes the note.
  const StoredNote({required this.id, required this.text, required this.tags, this.version = 1, this.locked = false});

  /// The id of the note.
  final String id;

  /// The text of the note.
  final String text;

  /// The tags of the note.
  final List<String> tags;

  /// The version of the note. Each change adds one.
  final int version;

  /// Whether nobody can change the note.
  final bool locked;
}

/// The notes, by id. A real app uses a database.
typedef NoteRows = Map<String, StoredNote>;

// #docregion handler
/// Replaces a note. The engine calls the methods in this sequence:
///
/// 1. [load] finds the note. A missing note gives `404`, and the other methods do not run.
/// 2. [ensureAuthorizedFor] refuses a locked note with `409`.
/// 3. The engine compares `If-Match` with [etag]. A different value gives `412`.
/// 4. [handleFound] writes the change.
final class PutNoteHandler extends ResourceHandler<IncomingPutNote, StoredNote> {
  /// Makes the handler with the [notes].
  PutNoteHandler(this.notes);

  /// The notes.
  final NoteRows notes;

  @override
  Future<Lookup<StoredNote>> load(IncomingPutNote incoming, RequestContext ctx) async =>
      switch (notes[incoming.noteId]) {
        final note? => Lookup.found(note),
        null => Lookup.missing(kind: NotFound('note', id: incoming.noteId)),
      };

  @override
  Checked<void> ensureAuthorizedFor(IncomingPutNote incoming, StoredNote resource, RequestContext ctx) =>
      resource.locked ? Fail(Issues.single(NoteLocked(resource.id))) : .ok;

  @override
  String etag(StoredNote resource) => '"${resource.id}.${resource.version}"';

  @override
  Future<Reply> handleFound(IncomingPutNote incoming, StoredNote note, RequestContext ctx) async {
    final changed = StoredNote(
      id: note.id,
      text: incoming.body.text,
      tags: incoming.body.tags,
      version: note.version + 1,
    );
    notes[note.id] = changed;
    ctx.note('note.version', changed.version);
    return Reply.ok(
      OutgoingNote.contract.of(OutgoingNote(id: changed.id, text: changed.text, tags: changed.tags)),
      headers: Headers.of({'etag': etag(changed)}),
    );
  }
}
// #enddocregion handler

// #docregion function
Checked<String> _readNoteId(RequestReader r) {
  final noteId = r.path('noteId', const TextRule(minLength: 1));
  return r.build(() => noteId.value);
}

/// `DELETE /notes/:noteId`: deletes a note.
const deleteNote = Endpoint<String>.delete(
  '/notes/:noteId',
  name: 'DeleteNote',
  incoming: RequestContract(name: 'IncomingDeleteNote', read: _readNoteId),
  responses: {204: ResponseSpec.empty()},
  issues: {NotFound.info},
  authentication: .none,
  description: 'Deletes a note.',
);

/// Deletes the note [noteId] from the [notes]. The incoming value comes first, the context second and the
/// dependencies third.
Future<Reply> removeNote(String noteId, RequestContext ctx, NoteRows notes) async {
  if (notes.remove(noteId) == null) return Reply.fail(NotFound('note', id: noteId));
  return const Reply.noContent();
}

/// The route of [deleteNote]: a function, with no handler class.
const deleteNoteRoute = Route<String, NoteRows>.handle(deleteNote, removeNote);
// #enddocregion function

// #docregion route
/// Builds the app with the routes of [putNote] and [deleteNote]. The route factory gets the dependencies, and gives
/// the handler.
Checked<SimpleApp<NoteRows>> buildPutNoteApp(NoteRows notes) => App.build(
  routes: const [Route.of(putNote, PutNoteHandler.new), deleteNoteRoute],
  root: notes,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
);
// #enddocregion route
