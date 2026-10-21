/// The samples of the guide to testing handlers with `MkApp`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart';

// #docregion app
/// A store of notes. Each method gives a `Fail` if the database fails.
abstract interface class NoteRepo {
  /// Gives the note with the [id], or `null`.
  Future<Checked<Note?>> find(String id);

  /// Saves the [note] with the [id].
  Future<Checked<void>> save(String id, Note note);
}

/// The dependencies: the store, and the generator of new ids.
typedef NoteRepoDeps = ({NoteRepo notes, IdGenerator ids});

Checked<Note> _readNewNote(RequestReader r) {
  final body = r.body(Note.contract.schema);
  return r.build(() => body());
}

/// `POST /notes`: adds a note for the caller.
const addNote = Endpoint<Note>.post(
  '/notes',
  name: 'AddNote',
  incoming: RequestContract(name: 'IncomingAddNote', read: _readNewNote, body: BodyRule.required),
  authentication: Authentication.required,
  idempotency: Idempotency.notApplicable(reason: 'the sample has no key store'),
  responses: {201: ResponseSpec.of(Note.contract)},
  issues: {Unavailable.info},
);

/// Saves the note with a new id, and writes a log line.
final class AddNoteHandler extends ActionHandler<Note> {
  /// Makes the handler.
  const AddNoteHandler(this.deps);

  /// The dependencies of the request.
  final NoteRepoDeps deps;

  @override
  Future<Reply> handle(Note incoming, RequestContext ctx) async {
    final id = deps.ids.next();
    final saved = await deps.notes.save(id, incoming);
    return Reply.from(saved, (_) {
      ctx.logger.info('note.added', {'noteId': id});
      return Reply.created(Note.contract.of(incoming), location: Uri.parse('/notes/$id'));
    });
  }
}

/// Gives the note, or `404`.
final class FindNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const FindNoteHandler(this.notes);

  /// The store.
  final NoteRepo notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => Reply.from(
    await notes.find(incoming),
    (note) => note == null ? Reply.fail(NotFound('note', incoming)) : Reply.ok(Note.contract.of(note)),
  );
}

/// The routes of the sample.
final noteRepoRoutes = <Route<Object?, NoteRepoDeps>>[
  Route<String, NoteRepoDeps>.of(getNote, (deps) => FindNoteHandler(deps.notes)),
  const Route<Note, NoteRepoDeps>.of(addNote, AddNoteHandler.new),
];
// #enddocregion app
