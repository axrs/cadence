# A backend for a front end

Build a backend for a front end (BFF): one app that serves the files of a browser app and its API, keeps the
tokens of the upstream services in a session, and calls those services for the browser.

## When to use it

| You want | Use |
|---|---|
| A browser app that never holds a token of an upstream service | A BFF: the browser has only a session cookie |
| One origin for the files and the API, so the browser needs no CORS | `StaticFiles` and the API routes in one app |
| A browser app that calls a public API with its own token | No BFF: the API with [CORS](security.md#cors) and a bearer token |
| A mobile app or a server as the caller | No BFF: [an authenticator](authentication.md) for bearer tokens |

The shape:

| Part | What it does |
|---|---|
| The browser | Loads the front end from the BFF, and calls only the BFF, with the session cookie |
| The BFF | Starts a session at the sign-in, keeps the upstream token in the data of the session, and calls the upstream service with it |
| The upstream service | Gets the token of the user and the trace of the request. It never sees the cookie |

The [cookbook recipe](../cookbook/backend-for-frontend.md) runs this BFF on shelf. cadence gives no HTTP client. The app brings its own:
`package:http`, the `HttpClient` of `dart:io`, or treble. The handlers call it through an interface of the app, so a
test gives a fake.

## Setup

The client of the app is an interface. `Notes` keeps the client and a [circuit breaker](outbound-calls.md), and
sends each call through `ctx.outbound`. That gives the call:

- the headers of the trace (`traceparent`), as the argument of the call;
- a timeout from `ctx.timeLeft()`, the time to the deadline of the request less a margin;
- the statuses that pass (`accept`), and an upstream issue for each other status;
- the breaker, which refuses calls with `503` when the upstream service fails;
- a client span, an `OutboundCall` step in the trace, and the metric `http.client.request.duration`.

<!-- sample: ../samples/lib/guides/backend_for_frontend.dart#client -->
```dart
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
```

The routes are the API under `/api` and the files of the front end at `/`. The authenticator of the app is the
`SessionAuthenticator` of the [browser sessions](authentication.md#browser-sessions):

<!-- sample: ../samples/lib/guides/backend_for_frontend.dart#routes -->
```dart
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
```

## Sign-in and sign-out

The sign-in gets a token from the upstream service, and keeps it in the data of a new session. The browser gets only
the session cookie: `__Host-session`, `HttpOnly`, `Secure` and `SameSite=Lax` ([Cookies](cookies.md)).
`replacing: ctx.identity` ends an old session of the caller, so each sign-in gives a new id. The sign-out ends the
session in the store and removes the cookie.

<!-- sample: ../samples/lib/guides/backend_for_frontend.dart#sign-in -->
```dart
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
    final answer = await notes(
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
```

Both endpoints have `Authentication.optional`, so the engine also checks them for writes from another site. That
stops a page of another site from signing the user in to an account of the attacker.

## Reads

A read takes the token from `ctx.identity?.sessionData`, adds it to the headers of `ctx.outbound`, and gives the
answer to the browser in the shape of the BFF. An upstream issue (`502`, `503` with `Retry-After`, `504`) goes to
the browser as a problem; the [outbound calls](outbound-calls.md#issues-and-statuses) guide lists them.

<!-- sample: ../samples/lib/guides/backend_for_frontend.dart#read -->
```dart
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
    final answer = await notes(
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
```

## Writes from another site

The browser sends the session cookie also with a form or a `fetch` of a page of another site. The engine refuses
such a write with `403` and `cadence.cross_site_request`, before the authenticator and the handler run. The app
gives no setting for it: the check is on for each endpoint whose authenticator reads a cookie. The rules, the
trusted origins and the exempt endpoints are in
[Writes from another site](authentication.md#writes-from-another-site).

## The front end

`StaticFiles` serves the build of the front end at `/`. A path with no file and no extension gets `index.html`, so
the router of the browser app gets each page. The `csp` adds the sources of the BFF to the
`Content-Security-Policy` of the HTML. Hashed assets get a cache of one year, and `index.html` gets `no-cache`.
See [Static files](static-files.md).

<!-- sample: ../samples/lib/guides/backend_for_frontend.dart#front-end -->
```dart
/// The build of the front end in memory. A real app reads the folder of the build with `DirectorySource`.
final frontEndFiles = InMemoryFileSource.text({
  'index.html': '<!doctype html><script src="/app.3f9a1c2b.js"></script>',
  'app.3f9a1c2b.js': 'fetch("/api/notes").then((r) => r.json()).then(console.log);',
});
```

A real app reads the folder of the build with `DirectorySource('public')` of `cadence_io`, which the server
adapters export. See [Static files](static-files.md).

## Options

A BFF has no options of its own. These settings of the other features matter most:

| Setting | Default | What it does |
|---|---|---|
| `Sessions(idle:, absolute:)` | 30 minutes, 12 hours | The end of a session with no use, and after the sign-in |
| `SessionCookie(...)` | `__Host-session`, `Lax` | The name and the attributes of the cookie |
| `CircuitBreaker(...)` | Opens at 50% failures of 10 calls in 30 seconds | When the BFF stops the calls to a failing service |
| `ctx.timeLeft(margin:)` | 250 ms | The time that the handler keeps for its response after the call |
| `SecurityPolicy.strict(crossSite:)` | `CrossSiteWrites()` | More trusted origins, `same-site`, and exempt endpoints |
| `StaticFiles(csp:, fallback:)` | No sources, no fallback | The `Content-Security-Policy` of the HTML, and the page of a single-page app |

The security defaults that a BFF depends on:

| Default | Why it matters |
|---|---|
| The session cookie is `HttpOnly`, `Secure`, `SameSite=Lax`, with the `__Host-` prefix | A script cannot read it, and it goes only to the BFF |
| A response to an authenticated caller gets `Cache-Control: no-store` | A shared cache does not keep the data of a user |
| A response that sets a cookie gets `Cache-Control: no-store` | A cache does not give the cookie of a user to another |
| A cross-site write gets `403` | Another site cannot use the session |
| No CORS | The front end and the API have one origin. Do not turn CORS on for a BFF |

## Issues and statuses

| Issue or status | When |
|---|---|
| 401 `cadence.authentication_invalid` | The upstream service refused the password at the sign-in |
| 401 `cadence.authentication_required` | A read or a write with no session, or with a session that ended |
| 403 `cadence.cross_site_request` | A write from a page of another site |
| 502 `cadence.upstream_failed` | The upstream service failed, or answered a status that the call does not accept |
| 503 `cadence.upstream_unavailable` | The upstream service answered `429` or `503`, or the breaker is open |
| 504 `cadence.upstream_timeout` | The call took longer than the time left of the request |

## Tests

A test uses `MkApp` with an in-memory session store and a fake of the client: no network. `MkRequest.cookie` sends
the session cookie.

<!-- sample: ../samples/test/backend_for_frontend_test.dart#fake -->
```dart
/// A fake of the notes API in the process: no network. It keeps the headers of each call.
final class FakeNotesApi implements NotesApi {
  /// The notes of each token.
  final stored = <String, List<String>>{'tok_ana': []};

  /// The headers of each call, in sequence.
  final calls = <Map<String, String>>[];

  /// The status of the next calls, for example `503`. `null` answers normally.
  int? failWith;

  @override
  Future<NotesAnswer> token(String user, String password, Map<String, String> headers) async {
    calls.add(headers);
    if (password != 'correct horse') return (status: 401, retryAfter: null, body: '');
    return (status: 200, retryAfter: null, body: 'tok_$user');
  }

  @override
  Future<NotesAnswer> notes(Map<String, String> headers) async {
    calls.add(headers);
    if (failWith case final status?) return (status: status, retryAfter: '5', body: '');
    return (status: 200, retryAfter: null, body: jsonEncode(stored[_token(headers)]));
  }

  @override
  Future<NotesAnswer> addNote(String text, Map<String, String> headers) async {
    calls.add(headers);
    stored[_token(headers)]!.add(text);
    return (status: 201, retryAfter: null, body: '');
  }

  String _token(Map<String, String> headers) => headers['authorization']!.substring('Bearer '.length);
}
```

<!-- sample: ../samples/test/backend_for_frontend_test.dart#test -->
```dart
late FakeNotesApi api;
late MkApp<BffDeps> app;

setUp(() {
  api = FakeNotesApi();
  final sessions = Sessions(store: InMemorySessionStore());
  app = MkApp(
    routes: bffRoutes(frontEndFiles),
    deps: (sessions: sessions, notes: Notes(api)),
    authenticator: sessions.authenticator(),
    work: const UnitOfWork.none(reason: 'the sessions are in memory, and the notes API is a fake'),
  );
});

Future<String> signIn({String? old}) async {
  var request = MkRequest.post('/api/sign-in', data: {'user': 'ana', 'password': 'correct horse'});
  if (old != null) request = request.cookie('__Host-session', old);
  final cookie = (await app.send(request)).headers.first('set-cookie')!;
  return cookie.substring('__Host-session='.length, cookie.indexOf(';'));
}

MkRequest notes(String id) => MkRequest.get('/api/notes').cookie('__Host-session', id);

test('a read sends the token of the session and the trace to the notes API', () async {
  final id = await signIn();
  final res = await app.send(notes(id));
  expect(res, allOf(hasStatus(200), hasHeader('cache-control', ['no-store'])));
  expect(api.calls.last, allOf(containsPair('authorization', 'Bearer tok_ana'), contains('traceparent')));
  expect(res.headers.first('set-cookie'), isNull);
});

test('a new sign-in replaces the old session', () async {
  final old = await signIn();
  final id = await signIn(old: old);
  expect(id, isNot(old));
  expect(await app.send(notes(old)), hasStatus(401));
  expect(await app.send(notes(id)), hasStatus(200));
});

test('a write from a page of another site gets 403, and the notes API gets no call', () async {
  final id = await signIn();
  final calls = api.calls.length;
  final write = MkRequest.post('/api/notes', data: {'text': 'Buy milk'}).cookie('__Host-session', id);
  expect(await app.send(write.header('sec-fetch-site', 'cross-site')), hasIssue(code: 'cadence.cross_site_request'));
  expect(api.calls, hasLength(calls));
  expect(await app.send(write.header('sec-fetch-site', 'same-origin')), hasStatus(204));
});

test('a 503 of the notes API is a 503 of the backend, with Retry-After', () async {
  final id = await signIn();
  api.failWith = 503;
  final res = await app.send(notes(id));
  expect(res, allOf(hasStatus(503), hasHeader('retry-after', ['5'])));
});

test('a page of the front end gets index.html with its Content-Security-Policy', () async {
  final page = await app.send(MkRequest.get('/notes/nte_1'));
  expect(utf8.decode(page.bytes), contains('<script'));
  expect(page.headers['content-security-policy'], contains("connect-src 'self'"));
});
```

`expectSecureDefaults` also checks the cross-site rule on each write ([Security](security.md#tests)).

## Limits

- cadence gives no HTTP client and no OAuth or OpenID Connect flow. The app does the token exchange with its
  client. A callback with `response_mode=form_post` needs `CrossSiteWrites(exempt:)`.
- The BFF does not refresh an upstream token. If the upstream service answers `401` for an old token, the call gives
  `502`. Put `401` in `accept`, and get a new token or end the session.
- A breaker keeps its state in the process. Each instance of the BFF opens its own breaker.
- A cross-site check trusts `Sec-Fetch-Site` and `Origin`. There is no double-submit token.

## See also

- The recipe [A backend for a front end](../cookbook/backend-for-frontend.md) runs this BFF on shelf, with
  `package:http` and a folder of files.
