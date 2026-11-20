/// The samples of the page about units of work, transactions and effects.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'contracts.dart';

// #docregion work
/// The committed texts of the notes, and the messages that the effects sent. A real app has a database here.
final class NotesDb {
  /// The committed text of each note, by id.
  final Map<String, String> texts = {};

  /// The messages that the effect handler sent.
  final List<String> sent = [];
}

/// The dependencies of one request: a copy of the texts that only this request changes.
final class NoteTx {
  /// Begins a transaction on the [db].
  NoteTx(this.db) : texts = Map.of(db.texts);

  /// The database.
  final NotesDb db;

  /// The texts as this transaction sees them.
  final Map<String, String> texts;
}

/// The unit of work: one transaction for each request, which the engine commits or rolls back.
///
/// The effect handlers run after the work closes, so they get the dependencies of `unbound`: a view of the
/// committed texts.
final notesWork = TransactionUnitOfWork<NotesDb, NoteTx, NoteTx>(
  begin: (db, options) async => Pass(NoteTx(db)),
  bind: (db, tx, work) => tx,
  commit: (tx) async {
    tx.db.texts
      ..clear()
      ..addAll(tx.texts);
    return Checked.ok;
  },
  rollback: (tx) async => Checked.ok,
  unbound: NoteTx.new,
);
// #enddocregion work

// #docregion effect
/// The event of a changed note. The handler records it, and the engine delivers it after the commit.
final class NoteChanged {
  /// Makes the event for the note [noteId].
  const NoteChanged(this.noteId);

  /// The id of the note.
  final String noteId;
}

/// The effects of the app: a `NoteChanged` goes to the other users after the commit.
final notesEffects = EffectRegistry<NoteTx>([
  EffectRoute.afterCommit<NoteChanged, NoteTx>(
    handle: (event, ctx, tx) async {
      tx.db.sent.add('note ${event.noteId} changed');
      return Checked.ok;
    },
  ),
]);
// #enddocregion effect

// #docregion handler
/// `PUT /notes/:noteId` for an action. An action has no current version to compare with `If-Match`, so the
/// endpoint has no preconditions.
const writeNote = Endpoint<IncomingPutNote>.put(
  '/notes/:noteId',
  name: 'WriteNote',
  incoming: IncomingPutNote.contract,
  preconditions: Preconditions.none,
  responses: {204: ResponseSpec.empty()},
  issues: {Conflict.info},
  authentication: .none,
  description: 'Writes the text of a note.',
);

/// Writes the text of a note, and records `NoteChanged`. If all the notes have more than 250 characters, the
/// handler refuses the request after the write. The engine then rolls back the write and drops the event.
final class WriteNoteHandler extends ActionHandler<IncomingPutNote> {
  /// Makes the handler on the transaction [tx].
  const WriteNoteHandler(this.tx);

  /// The transaction of the request.
  final NoteTx tx;

  @override
  Future<Reply> handle(IncomingPutNote incoming, RequestContext ctx) async {
    tx.texts[incoming.noteId] = incoming.body.text;
    ctx.effects.record(NoteChanged(incoming.noteId));
    final total = tx.texts.values.fold(0, (sum, text) => sum + text.length);
    if (total > 250) return Reply.fail(const Conflict(reason: 'quota_exceeded'));
    return const Reply.noContent();
  }
}

/// Builds the app. A response below `400` commits; the default of `commitWhen` is `Commit.statusBelow(400)`.
Checked<App<NotesDb, NoteTx>> buildNotesWorkApp(NotesDb db) => App.build<NotesDb, NoteTx>(
  routes: const [Route.of(writeNote, WriteNoteHandler.new)],
  root: db,
  work: notesWork,
  effects: EffectHandling(registry: notesEffects),
  commitWhen: Commit.statusBelow(400),
);
// #enddocregion handler
