/// The samples of the guide to outbound calls.
library;

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

import '../concepts/architecture.dart';

/// An answer of the archive service.
typedef ArchiveAnswer = ({int status, String? retryAfter, String body});

/// The HTTP client of the app for the archive service: it gets a URL and the headers, and gives the answer.
///
/// A real app uses `package:http`, the `HttpClient` of `dart:io`, or treble.
typedef ArchiveClient = Future<ArchiveAnswer> Function(Uri url, Map<String, String> headers);

// #docregion setup
/// The archive service: its client, its breaker and its bulkhead. Make one for the process, in the root.
final class Archive {
  /// Makes the archive service with the [client] of the app.
  Archive(this.url, this.client, {Clock clock = const Clock.system()})
    : breaker = CircuitBreaker('archive', minimumCalls: 5, openFor: const Duration(seconds: 20), clock: clock);

  /// The URL of the archive service.
  final Uri url;

  /// The HTTP client of the app.
  final ArchiveClient client;

  /// Opens after 5 calls in 30 seconds, if half of them fail.
  final CircuitBreaker breaker;

  /// Lets 20 calls run at the same time.
  final Bulkhead bulkhead = Bulkhead('archive', maxConcurrent: 20);

  /// Adds the gauges of the breaker and the bulkhead to the [registry], and gives the health check of the breaker.
  HealthCheck observe(MetricRegistry registry) {
    breaker.registerIn(registry);
    bulkhead.registerIn(registry);
    return HealthCheck.breaker(breaker);
  }
}
// #enddocregion setup

/// `GET /archive/:noteId`: a note from the archive service.
const getArchived = Endpoint<String>(
  name: 'GetArchived',
  method: HttpMethod.get,
  path: '/archive/:noteId',
  incoming: RequestContract<String>(name: 'IncomingGetArchived', read: readNoteId),
  authentication: .none,
  responses: {200: ResponseSpec.of(Note.contract)},
  issues: {NotFound.info, UpstreamFailed.info, UpstreamTimedOut.info, UpstreamUnavailable.info},
);

// #docregion handler
/// Reads a note from the archive service, through its breaker and its bulkhead.
final class GetArchivedHandler extends ActionHandler<String> {
  /// Makes the handler.
  const GetArchivedHandler(this.archive);

  /// The archive service.
  final Archive archive;

  @override
  Future<Reply> handle(String incoming, RequestContext ctx) async {
    final result = await ctx.outbound(
      'archive',
      method: HttpMethod.get,
      route: '/notes/{noteId}',
      status: (answer) => answer.status,
      // A 404 passes to the handler. Each other status that is not 2xx fails, and the breaker counts it.
      accept: {404},
      retryAfter: (answer) => answer.retryAfter,
      breaker: archive.breaker,
      bulkhead: archive.bulkhead,
      (headers) => archive.client(archive.url.resolve('/notes/$incoming'), headers),
    );
    return switch (result) {
      Pass(value: (status: 404, retryAfter: _, body: _)) => Reply.fail(NotFound('note', id: incoming)),
      Pass(value: (status: _, retryAfter: _, :final body)) => Reply.ok(Note.contract.of(Note(body))),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}
// #enddocregion handler
