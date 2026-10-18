/// The samples of the page about API versions and deprecation.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'architecture.dart';
import 'contracts.dart';

// #docregion policy
/// The versions of the notes API. Version 1 is deprecated, and goes away on 2027-04-01.
final notesVersions = VersionPolicy(
  scheme: VersionScheme.major,
  versions: [
    VersionInfo(
      const ApiVersion.major(1),
      released: DateTime.utc(2026),
      deprecated: DateTime.utc(2026, 10),
      sunset: DateTime.utc(2027, 4),
      migrationGuide: Uri.parse('https://example.com/notes/v2'),
    ),
    VersionInfo(const ApiVersion.major(2), released: DateTime.utc(2026, 10)),
  ],
);
// #enddocregion policy

// #docregion endpoints
/// `GET /notes/:noteId`: the text only in version 1, and the id, the text and the tags from version 2.
const getVersionedNote = Endpoint<String>.get(
  '/notes/:noteId',
  name: 'GetNote',
  incoming: RequestContract<String>(name: 'IncomingGetNote', read: readNoteId),
  responses: {
    200: ResponseSpec.byVersion([
      (ApiVersion.major(1), Note.contract),
      (ApiVersion.major(2), OutgoingNote.contract),
    ]),
  },
  issues: {NotFound.info},
  authentication: Authentication.none,
);

/// Gives the note in the contract of the version of the request.
final class GetVersionedNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetVersionedNoteHandler(this.notes);

  /// The store of the notes.
  final NoteStore notes;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async => switch (notes.notes[incoming]) {
    null => Reply.fail(NotFound('note', incoming)),
    final note when ctx.version < const ApiVersion.major(2) => Reply.ok(Note.contract.of(note)),
    final note => Reply.ok(OutgoingNote.contract.of(OutgoingNote(id: incoming, text: note.text, tags: const []))),
  };
}
// #enddocregion endpoints

/// A clock that gives a fixed time.
final class FixedClock implements Clock {
  /// Makes the clock at [time].
  const FixedClock(this.time);

  /// The time that the clock gives.
  final DateTime time;

  @override
  DateTime now() => time;
}

// #docregion app
/// Builds the app with the versions of `GetNote`. The [clock] decides if version 1 is retired.
Checked<App<NotesDeps, NotesDeps>> buildVersionedNotesApp(NotesDeps root, {Clock clock = const Clock.system()}) =>
    App.build<NotesDeps, NotesDeps>(
      routes: [Route.of(getVersionedNote, (deps) => GetVersionedNoteHandler(deps.notes))],
      root: root,
      work: const UnitOfWork.none(reason: 'the notes are in memory'),
      versions: notesVersions,
      clock: clock,
    );
// #enddocregion app
