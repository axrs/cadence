/// The shared contracts of the client guides: in an app, these are in the `_contracts` package.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart' show Note;

part 'notes_contracts.g.dart';

// #docregion issues
/// Another note has the same text. Clients get the code `notes.text_taken` with the text.
@IssueCode('notes.text_taken', status: 409)
final class TextTaken extends DomainIssue with _$TextTakenIssue {
  /// Makes the kind for the [text].
  const TextTaken(this.text);

  /// The public description of this kind. A client reads the kind back with it.
  static const info = _$TextTakenInfo;

  /// The text that another note has.
  final String text;
}

/// The notebook has no space for a new note.
@IssueCode('notes.notebook_full', status: 409)
final class NotebookFull extends DomainIssue with _$NotebookFullIssue {
  /// Makes the kind for the [limit].
  const NotebookFull(this.limit);

  /// The public description of this kind. A client reads the kind back with it.
  static const info = _$NotebookFullInfo;

  /// The maximum number of notes.
  final int limit;
}
// #enddocregion issues

// #docregion shared-issue
/// The app is too old. An interceptor of the server gives this kind for each endpoint.
@IssueCode('notes.app_too_old', status: 400)
final class AppTooOld extends DomainIssue with _$AppTooOldIssue {
  /// Makes the kind for the [minimum] version.
  const AppTooOld(this.minimum);

  /// The public description of this kind. A client reads the kind back with it.
  static const info = _$AppTooOldInfo;

  /// The oldest version of the app that the server accepts.
  final int minimum;
}
// #enddocregion shared-issue

// #docregion contracts
/// The request to read one note. The `toRequest` function lets a client make the request from the same contract.
final class IncomingFetchNote {
  /// Makes the request for the note [noteId].
  const IncomingFetchNote(this.noteId);

  /// The id of the note.
  final String noteId;

  static Checked<IncomingFetchNote> _read(RequestReader r) {
    final noteId = r.path('noteId', const TextRule(minLength: 1));
    return r.build(() => IncomingFetchNote(noteId.value));
  }

  static ClientRequestParts _toRequest(IncomingFetchNote v) => ClientRequestParts(path: {'noteId': v.noteId});

  /// The contract of the request.
  static const contract = RequestContract<IncomingFetchNote>(
    name: 'IncomingFetchNote',
    read: _read,
    toRequest: _toRequest,
  );
}

/// The request to make a note.
final class IncomingCreateNote {
  /// Makes the request for the [note].
  const IncomingCreateNote(this.note);

  /// The new note.
  final Note note;

  static Checked<IncomingCreateNote> _read(RequestReader r) {
    final note = r.body(Note.contract.schema);
    return r.build(() => IncomingCreateNote(note.value));
  }

  static ClientRequestParts _toRequest(IncomingCreateNote v) => ClientRequestParts(body: Note.contract.toData(v.note));

  /// The contract of the request.
  static const contract = RequestContract<IncomingCreateNote>(
    name: 'IncomingCreateNote',
    read: _read,
    toRequest: _toRequest,
    body: .required,
  );
}

/// `GET /notes/:noteId`: `200` with the note, or `404`.
const fetchNote = Endpoint<IncomingFetchNote>.get(
  '/notes/:noteId',
  name: 'FetchNote',
  incoming: IncomingFetchNote.contract,
  authentication: .none,
  responses: {
    200: ResponseSpec.of(Note.contract, headers: {'etag'}),
  },
  issues: {NotFound.info},
);

/// `POST /notes`: `201` with the note, or `409` if another note has the same text or the notebook is full.
const createNote = Endpoint<IncomingCreateNote>.post(
  '/notes',
  name: 'CreateNote',
  incoming: IncomingCreateNote.contract,
  authentication: .required,
  idempotency: Idempotency.required(),
  responses: {
    201: ResponseSpec.of(Note.contract, headers: {'location'}, name: 'NoteCreated'),
  },
  issues: {TextTaken.info, NotebookFull.info},
);
// #enddocregion contracts
