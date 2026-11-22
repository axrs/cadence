/// The samples of the guide to a backend for a front end.
library;

import 'dart:async';
import 'dart:convert';

import 'package:cadence/cadence.dart';
import 'package:cadence_auth/cadence_auth.dart';
import 'package:cadence_contract/cadence_contract.dart';

// #docregion client
/// An answer of the notes API: the status, the `Retry-After` header and the body.
typedef NotesAnswer = ({int status, String? retryAfter, String body});

/// The HTTP client of the app for the notes API. Each method sends the headers that it gets with its call.
///
/// A real app makes it with `package:http`, the `HttpClient` of `dart:io`, or treble. A test gives a fake.
abstract interface class NotesApi {
  /// `POST /tokens`: gives a token of the notes API for the [user] in the body, or `401`.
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

/// The dependencies of the routes: the sessions and the notes API.
typedef BffDeps = ({Sessions sessions, Notes notes});

/// A sign-in with a name and a password.
typedef IncomingSignIn = ({String user, String password});

/// A new note.
typedef IncomingNote = ({String text});

Checked<void> _readNothing(RequestReader r) => r.build(() {});

Checked<IncomingSignIn> _readSignIn(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingSignIn>(_signInBody));
  return r.build(() => body.value);
}

Checked<IncomingSignIn> _signInBody(ObjectReader f) {
  final user = f.required('user', const TextRule(maxLength: 100));
  final password = f.required('password', const TextRule(maxLength: 200));
  return f.build(() => (user: user.value, password: password.value));
}

Checked<IncomingNote> _readNote(RequestReader r) {
  final body = r.body(const ObjectRule<IncomingNote>(_noteBody));
  return r.build(() => body.value);
}

Checked<IncomingNote> _noteBody(ObjectReader f) {
  final text = f.required('text', const TextRule(minLength: 1, maxLength: 500));
  return f.build(() => (text: text.value));
}

/// The notes of the caller.
const _notes = Contract<List<String>>(name: 'Notes', schema: Many(TextRule()), toData: _list);

Object? _list(List<String> notes) => notes;

/// The issues of a call to the notes API.
const _upstream = {UpstreamFailed.info, UpstreamTimedOut.info, UpstreamUnavailable.info};

/// `POST /api/sign-in`. Each sign-in makes a new session.
const bffSignIn = Endpoint<IncomingSignIn>.post(
  '/api/sign-in',
  name: 'SignIn',
  incoming: RequestContract(name: 'IncomingSignIn', read: _readSignIn, body: .required),
  authentication: .optional,
  idempotency: Idempotency.notApplicable(reason: 'each sign-in makes a new session'),
  responses: {204: ResponseSpec.empty()},
  issues: {AuthenticationInvalid.info, ..._upstream},
);

/// `POST /api/sign-out`.
const bffSignOut = Endpoint<void>.post(
  '/api/sign-out',
  name: 'SignOut',
  incoming: RequestContract(name: 'IncomingSignOut', read: _readNothing),
  authentication: .optional,
  idempotency: Idempotency.notApplicable(reason: 'a second sign-out changes nothing'),
  responses: {204: ResponseSpec.empty()},
);

/// `GET /api/notes`. The notes of the caller, from the notes API.
const bffListNotes = Endpoint<void>.get(
  '/api/notes',
  name: 'ListNotes',
  incoming: RequestContract(name: 'IncomingListNotes', read: _readNothing),
  authentication: .required,
  responses: {200: ResponseSpec.of(_notes)},
  issues: _upstream,
);

/// `POST /api/notes`. Adds a note through the notes API.
const bffAddNote = Endpoint<IncomingNote>.post(
  '/api/notes',
  name: 'AddNote',
  incoming: RequestContract(name: 'IncomingNote', read: _readNote, body: .required),
  authentication: .required,
  idempotency: Idempotency.notApplicable(reason: 'the notes API keeps each note'),
  responses: {204: ResponseSpec.empty()},
  issues: _upstream,
);

// #docregion sign-in
/// Gets a token of the notes API for the user, then starts a session that keeps the token.
///
/// The browser gets only the cookie of the session. The token stays in the store.
final class SignInHandler extends ActionHandler<IncomingSignIn> {
  /// Makes the handler.
  const SignInHandler(this.sessions, this.notes);

  /// The sessions.
  final Sessions sessions;

  /// The notes API.
  final Notes notes;

  @override
  Future<Reply> handle(IncomingSignIn incoming, RequestContext ctx) async {
    final answer = await notes.call(
      ctx,
      HttpMethod.post,
      '/tokens',
      (headers) => notes.api.token(incoming.user, incoming.password, headers),
      // A 401 is a wrong password, not a failure of the notes API. The breaker does not count it.
      accept: {401},
    );
    switch (answer) {
      case Fail(:final issues):
        return Reply.reject(issues);
      case Pass(value: (status: 401, retryAfter: _, body: _)):
        return Reply.fail(const AuthenticationInvalid('password'));
      case Pass(value: (status: _, retryAfter: _, body: final token)):
        // An old session of the caller ends here, so the id of the cookie always changes.
        final started = await sessions.start(incoming.user, data: {'notesToken': token}, replacing: ctx.identity);
        return Reply.from(started, (started) => const Reply.noContent().cookie(started.cookie));
    }
  }
}

/// Ends the session in the store, and removes the cookie from the browser.
final class SignOutHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignOutHandler(this.sessions);

  /// The sessions.
  final Sessions sessions;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.from(await sessions.end(ctx.identity), (cookie) => const Reply.noContent().cookie(cookie));
}
// #enddocregion sign-in

// #docregion read
/// Gives the token of the notes API in the session of the caller, or `null` if the caller has no session.
String? tokenOf(RequestContext ctx) => switch (ctx.identity?.sessionData['notesToken']) {
  final String token => token,
  _ => null,
};

/// Reads the notes of the caller from the notes API, with the token of the session.
final class ListNotesHandler extends ActionHandler<void> {
  /// Makes the handler.
  const ListNotesHandler(this.notes);

  /// The notes API.
  final Notes notes;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    final token = tokenOf(ctx);
    if (token == null) return Reply.fail(const AuthenticationRequired());
    final answer = await notes.call(
      ctx,
      HttpMethod.get,
      '/notes',
      (headers) => notes.api.notes({...headers, 'authorization': 'Bearer $token'}),
    );
    return switch (answer) {
      Pass(value: (status: _, retryAfter: _, :final body)) => Reply.ok(
        _notes.of([for (final note in jsonDecode(body) as List<Object?>) '$note']),
      ),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}
// #enddocregion read

/// Adds a note through the notes API, with the token of the session.
final class AddNoteHandler extends ActionHandler<IncomingNote> {
  /// Makes the handler.
  const AddNoteHandler(this.notes);

  /// The notes API.
  final Notes notes;

  @override
  Future<Reply> handle(IncomingNote incoming, RequestContext ctx) async {
    final token = tokenOf(ctx);
    if (token == null) return Reply.fail(const AuthenticationRequired());
    final answer = await notes.call(
      ctx,
      HttpMethod.post,
      '/notes',
      (headers) => notes.api.addNote(incoming.text, {...headers, 'authorization': 'Bearer $token'}),
    );
    return Reply.from(answer, (_) => const Reply.noContent());
  }
}

// #docregion routes
/// The routes of the backend: the API of the front end under `/api`, and the files of the front end at `/`.
///
/// A path with no file and no extension, for example `/notes/nte_1`, gets `index.html`. The HTML gets a
/// `Content-Security-Policy` that allows only the scripts, the styles and the calls of the backend.
List<Route<Object?, BffDeps>> bffRoutes(FileSource frontEnd) => [
  Route.of(bffSignIn, (deps) => SignInHandler(deps.sessions, deps.notes)),
  Route.of(bffSignOut, (deps) => SignOutHandler(deps.sessions)),
  Route.of(bffListNotes, (deps) => ListNotesHandler(deps.notes)),
  Route.of(bffAddNote, (deps) => AddNoteHandler(deps.notes)),
  ...StaticFiles(
    '/',
    source: frontEnd,
    fallback: 'index.html',
    csp: "script-src 'self'; style-src 'self'; connect-src 'self'",
  ).routes<BffDeps>(),
];

/// Makes the app. The sessions keep the tokens in the [store]. The [api] is the client of the app.
Checked<SimpleApp<BffDeps>> buildBff({
  required SessionStore store,
  required NotesApi api,
  required FileSource frontEnd,
  Clock clock = const Clock.system(),
}) {
  final sessions = Sessions(store: store, clock: clock);
  return App.build(
    routes: bffRoutes(frontEnd),
    root: (sessions: sessions, notes: Notes(api, clock: clock)),
    authenticator: sessions.authenticator(),
    work: const UnitOfWork.none(reason: 'the sessions are in the store, and the notes are in the notes API'),
  );
}
// #enddocregion routes

// #docregion front-end
/// The build of the front end in memory. A real app reads the folder of the build with `DirectorySource`.
final frontEndFiles = InMemoryFileSource.text({
  'index.html': '<!doctype html><script src="/app.3f9a1c2b.js"></script>',
  'app.3f9a1c2b.js': 'fetch("/api/notes").then((r) => r.json()).then(console.log);',
});
// #enddocregion front-end
