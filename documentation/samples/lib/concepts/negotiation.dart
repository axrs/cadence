/// The samples of the page about codecs and content negotiation.
library;

import 'dart:convert' hide JsonCodec;
import 'dart:io' show gzip;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import 'architecture.dart';

// #docregion rendered
/// Gives the [note] as plain text or as HTML. The engine calls only the renderer of the media type that the client
/// accepts.
Reply noteAsText(Note note) => Reply.ok(
  Rendered({
    const MediaType('text', 'plain'): () => Pass(EncodedBody.bytes(utf8.encode(note.text))),
    const MediaType('text', 'html'): () =>
        Pass(EncodedBody.bytes(utf8.encode('<p>${htmlEscape.convert(note.text)}</p>'))),
  }),
);
// #enddocregion rendered

// #docregion messages
/// The German messages. A real app gives a message for each kind; the other kinds keep the English message.
final class GermanMessages extends EnglishIssueMessages {
  /// Makes the messages.
  const GermanMessages();

  @override
  String title(int status) => switch (status) {
    404 => 'Die Ressource wurde nicht gefunden',
    _ => super.title(status),
  };

  @override
  String message(Issue issue) => switch (issue.kind) {
    NotFound() => 'Die Notiz existiert nicht',
    _ => super.message(issue),
  };
}
// #enddocregion messages

// #docregion app
/// Builds the app of the notes with these settings:
///
/// - JSON for the responses, and JSON or a form for the request bodies.
/// - A `406` if the client accepts no media type of the app.
/// - English messages by default, and German messages for `Accept-Language: de`.
/// - `gzip` for a body of 1024 bytes or more, if the client accepts it.
Checked<App<NotesDeps, NotesDeps>> buildNegotiatedNotesApp(NotesDeps root) => App.build<NotesDeps, NotesDeps>(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  codecs: CodecRegistry(const [JsonCodec(), FormCodec()], fallback: const JsonCodec()),
  system: const SystemPolicy(strictAccept: true),
  languages: const {'de': GermanMessages()},
  interceptors: const [
    CompressionInterceptor([Compressor('gzip', _gzip)]),
  ],
);

List<int> _gzip(List<int> bytes) => gzip.encode(bytes);
// #enddocregion app
