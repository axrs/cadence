/// The samples of the guide to shared contracts and safe changes.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart' show Note;
import 'notes_contracts.dart';

// #docregion newer
/// The next release of the server adds the field `pinned` to a note. The clients that use `Note` still work.
final class PinnedNote {
  /// Makes a note.
  const PinnedNote(this.text, {this.pinned = false});

  /// The text.
  final String text;

  /// Whether the note stays at the top of the list.
  final bool pinned;

  /// The contract of the newer response.
  static const contract = Contract<PinnedNote>(name: 'Note', schema: ObjectRule(_read), toData: _toData);

  static Checked<PinnedNote> _read(ObjectReader f) {
    final text = f.required('text', const TextRule());
    final pinned = f.required('pinned', const Flag());
    return f.build(() => PinnedNote(text(), pinned: pinned()));
  }

  static Object? _toData(PinnedNote note) => {'text': note.text, 'pinned': note.pinned};
}

/// `GET /notes/:noteId` in the next release: the same route, with one more field in the response.
const fetchPinnedNote = Endpoint<IncomingFetchNote>.get(
  '/notes/:noteId',
  name: 'FetchNote',
  incoming: IncomingFetchNote.contract,
  authentication: Authentication.none,
  responses: {
    200: ResponseSpec.of(PinnedNote.contract, headers: {'etag'}),
  },
  issues: {NotFound.info},
);
// #enddocregion newer

final class _FetchPinnedNote extends ActionHandler<IncomingFetchNote> {
  const _FetchPinnedNote(this.notes);

  final Map<String, Note> notes;

  @override
  Future<Reply> handle(IncomingFetchNote incoming, RequestContext ctx) async => switch (notes[incoming.noteId]) {
    final note? => Reply.ok(
      PinnedNote.contract.of(PinnedNote(note.text, pinned: true)),
      headers: Headers.of({'etag': '"2"'}),
    ),
    null => Reply.fail(NotFound('note', incoming.noteId)),
  };
}

/// The routes of the next release.
const newerRoutes = <Route<Object?, Map<String, Note>>>[
  Route<IncomingFetchNote, Map<String, Note>>.of(fetchPinnedNote, _FetchPinnedNote.new),
];
