/// The samples of the Server-Sent Events part of `guides/streaming.md`.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

// #docregion event
/// A change of a note. As an item of a stream, it is one event with an id and a name.
final class NoteChanged implements SseEvent {
  /// Makes the change [eventId] of the note with the [text].
  const NoteChanged(this.eventId, this.text);

  /// The id of the change, for example `chg_7`. A browser sends the last id when it connects again.
  @override
  final String eventId;

  /// The text of the note after the change.
  final String text;

  /// The name of the event: a browser reads it with `addEventListener('note', …)`.
  @override
  String get eventType => 'note';

  /// The browser waits for its default time before it connects again.
  @override
  Duration? get retry => null;

  /// The contract of a change. The `data:` line of the event is this JSON.
  static const contract = Contract<NoteChanged>(name: 'NoteChanged', schema: ObjectRule(_read), toData: _toData);

  static Checked<NoteChanged> _read(ObjectReader f) {
    final id = f.required('id', const TextRule());
    final text = f.required('text', const TextRule());
    return f.build(() => NoteChanged(id.value, text.value));
  }

  static Object? _toData(NoteChanged change) => {'id': change.eventId, 'text': change.text};
}
// #enddocregion event

/// The store of the changes.
abstract interface class ChangeFeed {
  /// Gives each change after the change [afterId], or each change if [afterId] is `null`.
  Stream<Checked<NoteChanged>> after(String? afterId);
}

Checked<void> _readNothing(RequestReader r) => r.build(() {});

/// `GET /notes:changes`: each change of the notes, as a stream.
const noteChanges = Endpoint<void>.get(
  '/notes:changes',
  name: 'NoteChanges',
  incoming: RequestContract(name: 'IncomingNoteChanges', read: _readNothing),
  authentication: .none,
  responses: {200: ResponseSpec.stream(NoteChanged.contract)},
);

// #docregion handler
/// Gives the changes after the last event that the browser read.
final class NoteChangesHandler extends ActionHandler<void> {
  /// Makes the handler.
  const NoteChangesHandler(this.feed);

  /// The store.
  final ChangeFeed feed;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async => Reply.ok(
    // `ctx.lastEventId` is the header `Last-Event-ID`, or `null` on the first connection.
    StreamedPayload(NoteChanged.contract, feed.after(ctx.lastEventId), heartbeat: const Duration(seconds: 30)),
  );
}
// #enddocregion handler

/// The routes of the samples.
const changeRoutes = <Route<Object?, ChangeFeed>>[Route<void, ChangeFeed>.of(noteChanges, NoteChangesHandler.new)];
