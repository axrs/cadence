/// The client interface of the app for the notes API, and the calls through `ctx.outbound`.
library;

import 'dart:async';

import 'package:cadence/cadence.dart';
import 'package:cadence_contract/cadence_contract.dart';

// #docregion client
/// An answer of the notes API: the status, the `Retry-After` header and the body.
typedef NotesAnswer = ({int status, String? retryAfter, String body});

/// The HTTP client of the app for the notes API. Each method sends the headers that it gets with its call.
///
/// `HttpNotesApi` uses `package:http`. A test can give a fake.
abstract interface class NotesApi {
  /// `POST /tokens`: gives a token of the notes API for the user in the body, or `401`.
  Future<NotesAnswer> token(String user, String password, Map<String, String> headers);

  /// `GET /notes`: gives the notes of the caller as a JSON list of texts.
  Future<NotesAnswer> notes(Map<String, String> headers);

  /// `POST /notes`: adds a note with the [text].
  Future<NotesAnswer> addNote(String text, Map<String, String> headers);
}

/// The notes API, with its client and its breaker. Make one for the process, in the root.
final class Notes {
  /// Makes the notes API with the [api] client of the app.
  Notes(this.api, {Clock clock = const Clock.system()})
    : breaker = CircuitBreaker('notes-api', minimumCalls: 5, openFor: const Duration(seconds: 20), clock: clock);

  /// The client of the app.
  final NotesApi api;

  /// Opens after 5 calls in 30 seconds, if half of them fail.
  final CircuitBreaker breaker;

  /// Calls the notes API through `ctx.outbound`: in the trace, with the timeout of the request and the [breaker].
  ///
  /// A `2xx` or a status in [accept] passes. Each other status gives a `Fail` with an upstream issue.
  Future<Checked<NotesAnswer>> call(
    RequestContext ctx,
    HttpMethod method,
    String route,
    Future<NotesAnswer> Function(Map<String, String> headers) send, {
    Set<int> accept = const {},
  }) => ctx.outbound(
    'notes-api',
    method: method,
    route: route,
    status: (answer) => answer.status,
    accept: accept,
    retryAfter: (answer) => answer.retryAfter,
    breaker: breaker,
    // The headers have `traceparent`. The call stops at the deadline of the request, less a margin.
    (headers) => send(headers).timeout(ctx.timeLeft() ?? const Duration(seconds: 5)),
  );
}
// #enddocregion client
