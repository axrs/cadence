/// The server of the client guides: the handlers of the shared contracts.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart' show Note;
import 'notes_contracts.dart';

/// The dependencies of the server: the notes by id, and the ids of new notes.
typedef SharedNotesDeps = ({Map<String, Note> notes, IdGenerator ids});

final class _FetchNoteHandler extends ActionHandler<IncomingFetchNote> {
  const _FetchNoteHandler(this.notes);

  final Map<String, Note> notes;

  @override
  Future<Reply> handle(IncomingFetchNote incoming, RequestContext ctx) async => switch (notes[incoming.noteId]) {
    final note? => Reply.ok(Note.contract.of(note), headers: Headers.of({'etag': '"${note.text.hashCode}"'})),
    null => Reply.fail(NotFound('note', id: incoming.noteId)),
  };
}

final class _CreateNoteHandler extends ActionHandler<IncomingCreateNote> {
  const _CreateNoteHandler(this.deps);

  final SharedNotesDeps deps;

  /// The maximum number of notes.
  static const _limit = 100;

  @override
  Future<Reply> handle(IncomingCreateNote incoming, RequestContext ctx) async {
    final text = incoming.note.text;
    if (deps.notes.values.any((note) => note.text == text)) {
      return Reply.fail(TextTaken(text), at: IssuePath.body / 'text');
    }
    if (deps.notes.length >= _limit) return Reply.fail(const NotebookFull(_limit));
    final id = deps.ids.next();
    deps.notes[id] = incoming.note;
    return Reply.created(Note.contract.of(incoming.note), location: Uri.parse('/notes/$id'));
  }
}

/// The routes of the shared contracts.
final sharedNotesRoutes = <Route<Object?, SharedNotesDeps>>[
  Route<IncomingFetchNote, SharedNotesDeps>.of(fetchNote, (deps) => _FetchNoteHandler(deps.notes)),
  const Route<IncomingCreateNote, SharedNotesDeps>.of(createNote, _CreateNoteHandler.new),
];
