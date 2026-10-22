/// The shared contracts of the client guides: in an app, these are in the `_contracts` package.
library;

import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart' show Note;

// #docregion contracts
/// Another note has the same text. Clients get the code `notes.text_taken` with the text.
final class TextTaken extends DomainIssue {
  /// Makes the kind for the [text].
  const TextTaken(this.text);

  /// The public description of this kind. A client reads the kind back with `fromParams`.
  static const info = IssueInfo<TextTaken>('notes.text_taken', status: 409, fromParams: _fromParams);

  /// The text that another note has.
  final String text;

  static Checked<TextTaken> _fromParams(Map<String, Object?> params) => switch (params['text']) {
    final String text => Pass(TextTaken(text)),
    _ => Fail(Issues.single(const Required(), at: IssuePath.root / 'text')),
  };

  @override
  IssueInfo<TextTaken> get descriptor => info;

  @override
  Map<String, Object?> get params => {'text': text};
}

/// The request to read one note. The `toRequest` function lets a client make the request from the same contract.
final class IncomingFetchNote {
  /// Makes the request for the note [noteId].
  const IncomingFetchNote(this.noteId);

  /// The id of the note.
  final String noteId;

  static Checked<IncomingFetchNote> _read(RequestReader r) {
    final noteId = r.path('noteId', const TextRule(minLength: 1));
    return r.build(() => IncomingFetchNote(noteId()));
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
    return r.build(() => IncomingCreateNote(note()));
  }

  static ClientRequestParts _toRequest(IncomingCreateNote v) => ClientRequestParts(body: Note.contract.toData(v.note));

  /// The contract of the request.
  static const contract = RequestContract<IncomingCreateNote>(
    name: 'IncomingCreateNote',
    read: _read,
    toRequest: _toRequest,
    body: BodyRule.required,
  );
}

/// `GET /notes/:noteId`: `200` with the note, or `404`.
const fetchNote = Endpoint<IncomingFetchNote>.get(
  '/notes/:noteId',
  name: 'FetchNote',
  incoming: IncomingFetchNote.contract,
  authentication: Authentication.none,
  responses: {
    200: ResponseSpec.of(Note.contract, headers: {'etag'}),
  },
  issues: {NotFound.info},
);

/// `POST /notes`: `201` with the note, or `409` if another note has the same text.
const createNote = Endpoint<IncomingCreateNote>.post(
  '/notes',
  name: 'CreateNote',
  incoming: IncomingCreateNote.contract,
  authentication: Authentication.required,
  idempotency: Idempotency.required(),
  responses: {
    201: ResponseSpec.of(Note.contract, headers: {'location'}),
  },
  issues: {TextTaken.info},
);
// #enddocregion contracts
