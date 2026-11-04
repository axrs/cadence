/// The samples of the guide to security defaults, CORS and limits.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart';

/// A request to add a note.
final class IncomingAddNote {
  /// Makes the request.
  const IncomingAddNote(this.text);

  /// The text of the note.
  final String text;

  /// The contract of the request.
  static const contract = RequestContract<IncomingAddNote>(
    name: 'IncomingAddNote',
    read: _read,
    body: .required,
  );

  static Checked<IncomingAddNote> _read(RequestReader r) {
    final text = r.body(const ObjectRule<String>(_text));
    return r.build(() => IncomingAddNote(text.value));
  }

  static Checked<String> _text(ObjectReader f) {
    final text = f.required('text', const TextRule(maxLength: 2000));
    return f.build(() => text.value);
  }
}

// #docregion endpoint
/// `POST /notes`. A note is short, so the body limit of this endpoint is 4 KB, and the time limit is 5 seconds.
const addNote = Endpoint<IncomingAddNote>.post(
  '/notes',
  name: 'AddNote',
  incoming: IncomingAddNote.contract,
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a second note is harmless'),
  maxBodyBytes: 4 * 1024,
  timeouts: Timeouts(request: Duration(seconds: 5)),
  responses: {200: ResponseSpec.of(Note.contract)},
);
// #enddocregion endpoint

/// Adds a note to the store.
final class AddNoteHandler extends ActionHandler<IncomingAddNote> {
  /// Makes the handler.
  const AddNoteHandler(this.notes);

  /// The store.
  final NoteStore notes;

  @override
  Future<Reply> handle(IncomingAddNote incoming, RequestContext ctx) async {
    final note = Note(incoming.text);
    notes.notes['nte_${notes.notes.length + 1}'] = note;
    return Reply.ok(Note.contract.of(note));
  }
}

/// The routes of the notes.
final securedRoutes = <Route<Object?, NotesDeps>>[
  Route.of(getNote, (deps) => GetNoteHandler(deps.notes)),
  Route.of(addNote, (deps) => AddNoteHandler(deps.notes)),
];

// #docregion policy
/// The security policy of the server: the strict defaults, CORS for the web app, and a smaller limit of the
/// query.
const serverSecurity = SecurityPolicy.strict(
  cors: Cors.allow(origins: {'https://notes.example', 'https://*.notes.example'}),
  limits: RequestLimits.standard(queryParameters: 20),
);
// #enddocregion policy

/// Builds the app with the [security] policy.
Checked<App<NotesDeps, NotesDeps>> buildSecuredApp(NotesDeps root, {SecurityPolicy security = serverSecurity}) =>
    App.build<NotesDeps, NotesDeps>(
      routes: securedRoutes,
      root: root,
      work: const UnitOfWork.none(reason: 'the notes are in memory'),
      security: security,
    );
