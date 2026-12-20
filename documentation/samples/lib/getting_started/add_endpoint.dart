/// The samples of the page that adds an endpoint to a new project.
///
/// In a project of `cadence create`, each region is in a file of its own: the page names the file. The types outside
/// the regions are short copies of the types of the project.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

/// The rules of the fields of a note, as in `note_rules.dart` of the project.
abstract final class NoteRules {
  /// The title of a note: 1 to 200 characters.
  static const title = TextRule(minLength: 1, maxLength: 200, examples: ['Shopping']);

  /// The text of a note: 10 000 characters or fewer.
  static const text = TextRule(maxLength: 10000, examples: ['Milk, bread and tea.']);
}

/// A note in a response, as in `outgoing_note.dart` of the project.
final class OutgoingNote {
  /// Makes the note.
  const OutgoingNote({required this.id, required this.title, required this.text});

  /// The public id of the note.
  final String id;

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of a note.
  static const contract = Contract<OutgoingNote>(name: 'OutgoingNote', schema: ObjectRule(_read), toData: _toData);

  static Checked<OutgoingNote> _read(ObjectReader f) {
    final id = f.required('id', const TextRule());
    final title = f.required('title', NoteRules.title);
    final text = f.required('text', NoteRules.text);
    return f.build(() => OutgoingNote(id: id.value, title: title.value, text: text.value));
  }

  static Object? _toData(OutgoingNote note) => {'id': note.id, 'title': note.title, 'text': note.text};
}

/// A note of the service, as in `note.dart` of the project.
final class Note {
  /// Makes the note.
  const Note({required this.id, required this.title, required this.text});

  /// The public id, for example `nte_1`.
  final String id;

  /// The title.
  final String title;

  /// The text.
  final String text;
}

// #docregion contract
/// The body of a request to make a note.
final class IncomingCreateNote {
  /// Makes the request.
  const IncomingCreateNote({required this.title, required this.text});

  /// The title of the note.
  final String title;

  /// The text of the note.
  final String text;

  /// The contract of the request. A request with no body gets `422`.
  static const contract = RequestContract<IncomingCreateNote>(
    name: 'IncomingCreateNote',
    read: _read,
    body: .required,
  );

  static Checked<IncomingCreateNote> _read(RequestReader r) {
    final body = r.body(const ObjectRule<IncomingCreateNote>(_readBody));
    return r.build(() => body.value);
  }

  /// Reads the fields of the body. The issue of a field has its pointer, for example `/body/title`.
  static Checked<IncomingCreateNote> _readBody(ObjectReader f) {
    final title = f.required('title', NoteRules.title);
    final text = f.required('text', NoteRules.text);
    return f.build(() => IncomingCreateNote(title: title.value, text: text.value));
  }
}

/// `POST /notes`: makes a note.
const createNote = Endpoint<IncomingCreateNote>.post(
  '/notes',
  name: 'CreateNote',
  incoming: IncomingCreateNote.contract,
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: 'a second request makes a second note'),
  description: 'Make a note.',
  responses: {
    201: ResponseSpec.of(OutgoingNote.contract, headers: {'location'}),
  },
);
// #enddocregion contract

/// Keeps the notes.
abstract interface class NoteStore {
  // #docregion store-interface
  /// Keeps a new note, and gives it with its new id.
  ///
  /// If the store fails, the result is a `Fail`. This method does not throw.
  Future<Checked<Note>> create({required String title, required String text});
  // #enddocregion store-interface
}

/// A [NoteStore] in memory.
final class InMemoryNoteStore implements NoteStore {
  /// Makes the store with the [notes].
  InMemoryNoteStore([Iterable<Note> notes = const []]) : _notes = {for (final note in notes) note.id: note};

  final Map<String, Note> _notes;

  // #docregion store-memory
  @override
  Future<Checked<Note>> create({required String title, required String text}) async {
    final note = Note(id: 'nte_${_notes.length + 1}', title: title, text: text);
    _notes[note.id] = note;
    return Pass(note);
  }
  // #enddocregion store-memory
}

/// The dependencies that the route factories get, as in `my_notes_deps.dart` of the project.
final class MyNotesDeps {
  /// Makes the dependencies.
  const MyNotesDeps({required this.notes});

  /// The store of the notes.
  final NoteStore notes;
}

// #docregion handler
/// Makes a note.
///
/// If the store fails, the reply has the issues of the store. Else the reply is `201` with the note and its
/// `Location`. The handler does not throw.
final class CreateNoteHandler extends ActionHandler<IncomingCreateNote> {
  /// Makes the handler with the store of the notes.
  CreateNoteHandler(this._notes);

  final NoteStore _notes;

  /// The route of `CreateNote`.
  static const route = Route<IncomingCreateNote, MyNotesDeps>.of(createNote, _create);

  static CreateNoteHandler _create(MyNotesDeps deps) => CreateNoteHandler(deps.notes);

  @override
  Future<Reply> handle(IncomingCreateNote incoming, RequestContext ctx) async => Reply.from(
    await _notes.create(title: incoming.title, text: incoming.text),
    (note) => Reply.created(
      OutgoingNote.contract.of(OutgoingNote(id: note.id, title: note.title, text: note.text)),
      location: Uri.parse('/notes/${note.id}'),
    ),
  );
}
// #enddocregion handler
