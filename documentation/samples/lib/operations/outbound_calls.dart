/// The samples of the outbound calls on the page about OpenTelemetry.
library;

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
  issues: {UpstreamFailed.info, UpstreamTimedOut.info, UpstreamUnavailable.info},
);

// #docregion outbound
/// Reads a note from the archive service, with the `HttpClient` of `dart:io`.
///
/// The call sends the trace of the request, and it stops 250 milliseconds before the deadline of the request. The
/// trace, the spans and the metrics record the call.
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
    final result = await ctx.outbound(
      'archive',
      method: HttpMethod.get,
      route: '/notes/{noteId}',
      status: (answer) => answer.status,
      requestId: true,
      (headers) async {
        final request = await client.getUrl(archive.resolve('/notes/$incoming')).timeout(timeout);
        headers.forEach(request.headers.set);
        final response = await request.close().timeout(timeout);
        final text = await utf8.decodeStream(response).timeout(timeout);
        return (status: response.statusCode, retryAfter: response.headers.value('retry-after'), text: text);
      },
    );
    // A 2xx passes. A 429 or a 503 gives `UpstreamUnavailable`, and another status gives `UpstreamFailed`.
    final checked = result.andThen(
      (answer) => UpstreamAnswer.check('archive', answer.status, retryAfter: answer.retryAfter).map((_) => answer.text),
    );
    return switch (checked) {
      Pass(value: final text) => Reply.ok(Note.contract.of(Note(text))),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}
// #enddocregion outbound
