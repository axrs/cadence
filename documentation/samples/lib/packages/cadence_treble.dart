/// The samples of the README of `cadence_treble`.
library;

import 'package:cadence/cadence.dart' show RequestContext;
import 'package:cadence_contract/cadence_contract.dart';
import 'package:cadence_treble/cadence_treble.dart';
import 'package:treble/treble.dart' as treble;

import '../clients/notes_contracts.dart';
import '../concepts/architecture.dart' show Note;

/// The screen of the sample: it shows a note, the issues of a problem, or an offline message.
final class NoteScreen {
  /// The texts that the screen shows.
  final shown = <String>[];

  /// Shows the [note].
  void show(Note note) => shown.add(note.text);

  /// Shows the codes of the [issues].
  void showIssues(Issues issues) => shown.addAll(issues.map((issue) => issue.code));

  /// Shows that the [failure] stopped the call.
  void offline(treble.HttpFailure failure) => shown.add('offline');
}

/// Sends a typed call through the [wire], and shows the result on the [screen].
Future<void> showNote(treble.Wire wire, NoteScreen screen) async {
  final NoteScreen(:show, :showIssues, :offline) = screen;
  // #docregion typed
  final client = CadenceClient(
    api: treble.Api(base: Uri.parse('https://notes.example'), wire: wire),
  );
  final result = await fetchNote.call(client, const IncomingFetchNote('nte_1'));
  switch (result) {
    case treble.Ok(value: Answered(:final Note body)):
      show(body);
    case treble.Ok(value: ProblemResponse(:final issues)):
      showIssues(issues);
    case treble.Ok(value: Answered() || NoBody()):
      break;
    case treble.Err(:final failure):
      offline(failure);
  }
  // #enddocregion typed
}

/// A session that gets a new token when the server gives `401`.
abstract interface class Session {
  /// Gets a new token. Gives `true` if the client can send the request again.
  Future<bool> refresh();
}

/// Makes a client with the issues of the notes, three attempts, and a new token after a `401`.
CadenceClient retryingClient(treble.Api api, Session auth) {
  // #docregion options
  final client = CadenceClient(
    api: api,
    issues: IssueCatalog.standard().withDomain([TextTaken.info]),
    retry: const ClientRetry.standard(maxAttempts: 3),
    onUnauthorized: () => auth.refresh(),
  );
  // #enddocregion options
  return client;
}

/// Gets the rates in a handler, before the deadline of the request.
Future<Checked<treble.Response>> ratesOf(treble.Api api, RequestContext ctx) async {
  // #docregion deadline
  final rates = await api.get('/rates', timeouts: ctx.timeouts()).checked(service: 'rates');
  // #enddocregion deadline
  return rates;
}

/// Reads a note from the JSON of a response.
treble.Result<Note> readNote(Object? json) => switch (json) {
  {'text': final String text} => treble.Ok(Note(text)),
  _ => const treble.Err(treble.DecodeFailure('The JSON value is not a note.')),
};

/// Gets the note [id] from an other service.
Future<Checked<Note>> noteOf(treble.Api api, String id) async {
  // #docregion outbound
  final Checked<Note> note = await api
      .get('/notes/$id')
      .andThen((response) => response.json.decode(readNote))
      .checked(service: 'notes');
  // #enddocregion outbound
  return note;
}
