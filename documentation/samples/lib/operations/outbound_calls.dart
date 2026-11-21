/// The samples of the outbound calls on the page about OpenTelemetry.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart';

/// `GET /archive/:noteId`: a note from the archive service.
const getArchivedNote = Endpoint<String>(
  name: 'GetArchivedNote',
  method: HttpMethod.get,
  path: '/archive/:noteId',
  incoming: RequestContract<String>(name: 'IncomingGetArchivedNote', read: readNoteId),
  authentication: .none,
  responses: {200: ResponseSpec.of(Note.contract)},
  issues: {UpstreamFailed.info, UpstreamTimedOut.info},
);

// #docregion outbound
/// Reads a note from the archive service, with the `HttpClient` of `dart:io`.
///
/// The call sends the trace of the request. It stops 250 milliseconds before the deadline of the request.
final class GetArchivedNoteHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetArchivedNoteHandler(this.archive, this.client);

  /// The URL of the archive service.
  final Uri archive;

  /// The HTTP client of the app.
  final HttpClient client;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final timeout = ctx.timeLeft() ?? const Duration(seconds: 10);
    try {
      final request = await client.getUrl(archive.resolve('/notes/$incoming')).timeout(timeout);
      ctx.outboundHeaders(requestId: true).forEach(request.headers.set);
      final response = await request.close().timeout(timeout);
      final text = await utf8.decodeStream(response).timeout(timeout);
      if (response.statusCode != 200) {
        return Reply.fail(UpstreamFailed('archive', upstreamStatus: response.statusCode));
      }
      return Reply.ok(Note.contract.of(Note(text)));
    } on TimeoutException {
      return Reply.fail(const UpstreamTimedOut('archive'));
    } on IOException catch (error) {
      return Reply.fail(UpstreamFailed('archive', cause: error));
    }
  }
}
// #enddocregion outbound
