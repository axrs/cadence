/// The samples of the guide to testing effects, jobs and webhooks.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart';

// #docregion app
/// The event that a new note was added.
final class NoteAdded {
  /// Makes the event for the note with the [text].
  const NoteAdded(this.text);

  /// The text of the note.
  final String text;

  /// The contract of the event. The outbox keeps the event as this Data.
  static const contract = Contract<NoteAdded>(name: 'NoteAdded', schema: ObjectRule(_read), toData: _toData);

  static Checked<NoteAdded> _read(ObjectReader f) {
    final text = f.required('text', const TextRule());
    return f.build(() => NoteAdded(text()));
  }

  static Object? _toData(NoteAdded event) => {'text': event.text};
}

/// A system that the app tells about each new note.
abstract interface class Inbox {
  /// Tells the system about the [text]. Gives a `Fail` if the system does not answer.
  Future<Checked<void>> notify(String text);
}

/// The dependencies: the notes in memory, and the inbox.
typedef InboxDeps = ({List<String> notes, Inbox inbox});

/// The event goes through the outbox. The engine also tries it at once after the response.
final inboxEffects = EffectRegistry<InboxDeps>([
  EffectRoute.outbox<NoteAdded, InboxDeps>(
    NoteAdded.contract,
    eager: true,
    handle: (event, ctx, deps) => deps.inbox.notify(event.text),
  ),
]);

Checked<Note> _readNote(RequestReader r) {
  final body = r.body(Note.contract.schema);
  return r.build(() => body());
}

/// `POST /notes`: adds a note, and records the event.
const postNote = Endpoint<Note>.post(
  '/notes',
  name: 'PostNote',
  incoming: RequestContract(name: 'IncomingPostNote', read: _readNote, body: BodyRule.required),
  authentication: Authentication.none,
  idempotency: Idempotency.notApplicable(reason: 'the sample has no key store'),
  responses: {204: ResponseSpec.empty()},
);

/// Adds the note, and records `NoteAdded`. The handler does not call the inbox.
final class PostNoteHandler extends ActionHandler<Note> {
  /// Makes the handler.
  const PostNoteHandler(this.deps);

  /// The dependencies of the request.
  final InboxDeps deps;

  @override
  Future<Reply> handle(Note incoming, RequestContext ctx) async {
    deps.notes.add(incoming.text);
    ctx.effects.record(NoteAdded(incoming.text));
    return const Reply.noContent();
  }
}

/// The routes of the sample.
const inboxRoutes = <Route<Object?, InboxDeps>>[Route<Note, InboxDeps>.of(postNote, PostNoteHandler.new)];
// #enddocregion app
