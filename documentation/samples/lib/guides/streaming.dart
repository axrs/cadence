/// The samples of the guide to streamed responses and exports.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart';

/// A store that gives its notes one at a time, as a database cursor does.
abstract interface class NoteFeed {
  /// Gives each note. A `Fail` item ends the stream: the store failed in the middle.
  Stream<Checked<Note>> all();
}

Checked<void> _readNothing(RequestReader r) => r.build(() {});

// #docregion endpoint
/// `GET /notes:export`: each note, as a stream. The client chooses NDJSON or CSV with `Accept`.
const exportNotes = Endpoint<void>.get(
  '/notes:export',
  name: 'ExportNotes',
  incoming: RequestContract(name: 'IncomingExportNotes', read: _readNothing),
  authentication: Authentication.none,
  responses: {200: ResponseSpec.stream(Note.contract)},
);
// #enddocregion endpoint

// #docregion handler
/// Gives the notes as a stream. The engine pulls each item when the client can take it, and checks each item
/// against the contract.
final class ExportNotesHandler extends ActionHandler<void> {
  /// Makes the handler.
  const ExportNotesHandler(this.feed);

  /// The store.
  final NoteFeed feed;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async => Reply.ok(StreamedPayload(Note.contract, feed.all()));
}
// #enddocregion handler

/// The routes of the sample.
const streamRoutes = <Route<Object?, NoteFeed>>[Route<void, NoteFeed>.of(exportNotes, ExportNotesHandler.new)];
