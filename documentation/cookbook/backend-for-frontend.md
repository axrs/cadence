# A backend for a front end

Serve a browser app and its API from one app on shelf. The app keeps the token of an upstream API in a session, and
calls that API for the browser with `package:http`. The code is in
[`examples/cookbook/bff`](../../examples/cookbook/bff).

## When to use it

| You want | Use |
|---|---|
| A browser app that never holds a token of an upstream service | A BFF: the browser has only a session cookie |
| One origin for the files and the API, so the browser needs no CORS | `StaticFiles` and the API routes in one app |
| A browser app that calls a public API with its own token | No BFF: the API with [CORS](../guides/security.md#cors) and a bearer token |
| A mobile app or a server as the caller | No BFF: [an authenticator](../guides/authentication.md) for bearer tokens |

## The problem

A notes app runs in the browser. The notes are in a notes API that needs a token. A token in the browser is open to
each script of the page, so the browser must not hold it. The browser must also not call the notes API with CORS,
and a page of another site must not write notes with the session of the user.

## The solution

- The BFF serves the files of the front end from the folder `public/` at `/`, with `DirectorySource`. Each page of
  the app gets `index.html`, with a `Content-Security-Policy` that allows only the BFF.
- `POST /api/sign-in` gets a token from the notes API, and starts a session that keeps it. The browser gets only the
  session cookie: `__Host-session`, `HttpOnly`, `Secure`, `SameSite=Lax`.
- `GET /api/notes` and `POST /api/notes` call the notes API with the token, through `ctx.outbound`: with the trace
  headers, the time left of the request, and a circuit breaker.
- The engine refuses a write from another site with `403`, before the handler runs.
- `POST /api/sign-out` ends the session and removes the cookie.

The front end and the API have one origin, so the app has no CORS.

## The code

The client of the app is an interface, so a test can give a fake. `Notes` keeps the client and a
[circuit breaker](../guides/outbound-calls.md), and sends each call through `ctx.outbound`. That gives the call:

- the headers of the trace (`traceparent`), as the argument of the call;
- a timeout from `ctx.timeLeft()`, the time to the deadline of the request less a margin;
- the statuses that pass (`accept`), and an upstream issue for each other status;
- the breaker, which refuses calls with `503` when the upstream service fails;
- a client span, an `OutboundCall` step in the trace, and the metric `http.client.request.duration`.

<!-- sample: ../../examples/cookbook/bff/lib/notes_api.dart#client -->
```dart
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
```

The client with `package:http`. cadence gives no HTTP client, so the app brings its own:

<!-- sample: ../../examples/cookbook/bff/lib/http_notes_api.dart#http -->
```dart
/// A [NotesApi] that sends each call with `package:http` to the notes API at [url].
///
/// An error of the network is an `Exception` of `package:http`. `ctx.outbound` gives `UpstreamFailed` for it.
final class HttpNotesApi implements NotesApi {
  /// Makes the client of the notes API at [url]. Give a [client] to share one, or for a test.
  HttpNotesApi(this.url, {http.Client? client}) : client = client ?? http.Client();

  /// The URL of the notes API, for example `http://localhost:8081`.
  final Uri url;

  /// The HTTP client. It keeps the connections between calls.
  final http.Client client;

  @override
  Future<NotesAnswer> token(String user, String password, Map<String, String> headers) async => _answer(
    await client.post(
      url.resolve('/tokens'),
      headers: {...headers, 'content-type': 'application/json'},
      body: jsonEncode({'user': user, 'password': password}),
    ),
  );

  @override
  Future<NotesAnswer> notes(Map<String, String> headers) async =>
      _answer(await client.get(url.resolve('/notes'), headers: headers));

  @override
  Future<NotesAnswer> addNote(String text, Map<String, String> headers) async => _answer(
    await client.post(
      url.resolve('/notes'),
      headers: {...headers, 'content-type': 'application/json'},
      body: jsonEncode({'text': text}),
    ),
  );

  /// Closes the connections of the [client].
  void close() => client.close();

  static NotesAnswer _answer(http.Response response) =>
      (status: response.statusCode, retryAfter: response.headers['retry-after'], body: response.body);
}
```

The sign-in keeps the upstream token in the data of a new session. `replacing: ctx.identity` ends an old session of the
caller, so each sign-in gives a new id. The sign-out ends the session in the store and removes the cookie:

<!-- sample: ../../examples/cookbook/bff/lib/app.dart#sign-in -->
```dart
/// Gets a token of the notes API for the user, then starts a session that keeps the token.
///
/// The browser gets only the cookie of the session. The token stays in the store.
final class SignInHandler extends ActionHandler<IncomingSignIn> {
  /// Makes the handler.
  const SignInHandler(this.root);

  /// The root of the app.
  final BffRoot root;

  @override
  Future<Reply> handle(IncomingSignIn incoming, RequestContext ctx) async {
    final notes = root.notes;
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
        final started = await root.sessions.start(
          incoming.user,
          data: {'notesToken': token},
          replacing: ctx.identity,
        );
        return Reply.from(started, (started) => const Reply.noContent().cookie(started.cookie));
    }
  }
}

/// Ends the session in the store, and removes the cookie from the browser.
final class SignOutHandler extends ActionHandler<void> {
  /// Makes the handler.
  const SignOutHandler(this.root);

  /// The root of the app.
  final BffRoot root;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async =>
      Reply.from(await root.sessions.end(ctx.identity), (cookie) => const Reply.noContent().cookie(cookie));
}
```

Both endpoints have `Authentication.optional`, so the engine also checks them for writes from another site. That
stops a page of another site from signing the user in to an account of the attacker.

A read takes the token from `ctx.identity?.sessionData`, and gives the answer in the shape of the BFF. An upstream issue
goes to the browser as a problem: [outbound calls](../guides/outbound-calls.md#issues-and-statuses) lists them. The
session cookie also comes with a form or a `fetch` of a page of another site. The engine refuses such a write before
the handler runs: see [writes from another site](../guides/authentication.md#writes-from-another-site).

<!-- sample: ../../examples/cookbook/bff/lib/app.dart#notes -->
```dart
/// Gives the token of the notes API in the session of the caller, or `null` if the caller has no session.
String? tokenOf(RequestContext ctx) => switch (ctx.identity?.sessionData['notesToken']) {
  final String token => token,
  _ => null,
};

/// Reads the notes of the caller from the notes API, with the token of the session.
final class ListNotesHandler extends ActionHandler<void> {
  /// Makes the handler.
  const ListNotesHandler(this.root);

  /// The root of the app.
  final BffRoot root;

  @override
  Future<Reply> handle(void incoming, RequestContext ctx) async {
    final token = tokenOf(ctx);
    if (token == null) return Reply.fail(const AuthenticationRequired());
    final answer = await root.notes(
      ctx,
      HttpMethod.get,
      '/notes',
      (headers) => root.notes.api.notes({...headers, 'authorization': 'Bearer $token'}),
    );
    return switch (answer) {
      Pass(value: (status: _, retryAfter: _, :final body)) => Reply.from(
        _notesIn(body),
        (notes) => Reply.ok(Bff.notesContract.of(notes)),
      ),
      Fail(:final issues) => Reply.reject(issues),
    };
  }
}

/// Reads the notes in the [body] of the notes API. If the body is not a list of texts, gives `UpstreamFailed` (502).
Checked<List<String>> _notesIn(String body) => const JsonCodec()
    .decode(utf8.encode(body))
    .andThen(const Many(TextRule()).parse)
    .mapIssues((issues) => Issues.single(UpstreamFailed('notes', cause: issues)));

/// Adds a note through the notes API, with the token of the session.
final class AddNoteHandler extends ActionHandler<IncomingNote> {
  /// Makes the handler.
  const AddNoteHandler(this.root);

  /// The root of the app.
  final BffRoot root;

  @override
  Future<Reply> handle(IncomingNote incoming, RequestContext ctx) async {
    final token = tokenOf(ctx);
    if (token == null) return Reply.fail(const AuthenticationRequired());
    final answer = await root.notes(
      ctx,
      HttpMethod.post,
      '/notes',
      (headers) => root.notes.api.addNote(incoming.text, {...headers, 'authorization': 'Bearer $token'}),
    );
    return Reply.from(answer, (_) => const Reply.noContent());
  }
}
```

The routes, with the files of the front end, and the app. `StaticFiles` gives hashed assets a cache of one year, and
`index.html` gets `no-cache`:

<!-- sample: ../../examples/cookbook/bff/lib/app.dart#app -->
```dart
/// The routes of the backend: the API of the front end under `/api`, and the files of the front end at `/`.
///
/// A path with no file and no extension, for example `/notes/nte_1`, gets `index.html`. The HTML gets a
/// `Content-Security-Policy` that allows only the scripts, the styles and the calls of the backend.
List<Route<Object?, BffRoot>> bffRoutes(FileSource frontEnd) => [
  const Route<IncomingSignIn, BffRoot>.of(Bff.signIn, SignInHandler.new),
  const Route<void, BffRoot>.of(Bff.signOut, SignOutHandler.new),
  const Route<void, BffRoot>.of(Bff.listNotes, ListNotesHandler.new),
  const Route<IncomingNote, BffRoot>.of(Bff.addNote, AddNoteHandler.new),
  ...StaticFiles(
    '/',
    source: frontEnd,
    fallback: 'index.html',
    csp: "script-src 'self'; style-src 'self'; connect-src 'self'",
  ).routes<BffRoot>(),
];

/// Builds the app from the [root]. The function does no I/O.
///
/// The authenticator reads the session cookie. Thus the engine refuses each write from another site. The tooling
/// commands give another [auth].
Checked<SimpleApp<BffRoot>> buildBff(
  BffRoot root, {
  Authenticator<BffRoot>? auth,
  SecurityPolicy security = const SecurityPolicy.strict(),
}) => App.build(
  routes: bffRoutes(root.frontEnd),
  root: root,
  authenticator: auth ?? root.sessions.authenticator(),
  work: const UnitOfWork.none(reason: 'the sessions are in the store, and the notes are in the notes API'),
  security: security,
);
```

`bin/server.dart` serves the app with `serveShelf`. The sessions are in memory:

<!-- sample: ../../examples/cookbook/bff/bin/server.dart#server -->
```dart
Future<void> main() {
  final notesApi = Uri.parse(Platform.environment['NOTES_API_URL'] ?? 'http://localhost:8081');
  // The sessions are in memory, so a restart signs each browser out. Use a store of a database in production.
  final root = BffRoot(
    sessions: Sessions(store: InMemorySessionStore()),
    notes: Notes(HttpNotesApi(notesApi)),
    frontEnd: DirectorySource('public'),
  );
  return serveShelf(
    () async => buildBff(root, security: const SecurityPolicy.strict(environment: .local)),
    port: int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080,
  );
}
```

To run it, start the fake notes API, then the BFF, and open `http://localhost:8080`:

```sh
cd examples/cookbook/bff
dart run bin/fake_notes_api.dart &
dart run bin/server.dart
curl -i -X POST localhost:8080/api/sign-in -H 'content-type: application/json' \
  -d '{"user": "ana", "password": "correct horse"}'
```

A browser accepts a `Secure` cookie from `http://localhost`, so the sign-in works on a local machine.

## The tests

The tests start a fake notes API and the BFF on local ports, and send requests with the `HttpClient` of `dart:io`,
as a browser does:

<!-- sample: ../../examples/cookbook/bff/test/bff_test.dart#flow -->
```dart
test('a browser signs in, reads and adds notes through the notes API, and signs out', () async {
  final id = await signIn();
  expect(upstream.calls.single.path, '/tokens');

  final same = {'sec-fetch-site': 'same-origin', 'origin': bff.origin};
  expect((await send('POST', '/api/notes', cookie: id, json: {'text': 'Buy milk'}, headers: same)).status, 204);
  final read = await send('GET', '/api/notes', cookie: id);
  expect(read.status, 200);
  expect(jsonDecode(read.body), ['Buy milk']);
  expect(read.headers.value('cache-control'), 'no-store');
  // The notes API gets the token of the session and the trace of the request, never the cookie.
  final call = upstream.calls.last;
  expect(call.headers, allOf(containsPair('authorization', 'Bearer tok_ana'), contains('traceparent')));
  expect(call.headers, isNot(contains('cookie')));

  final out = await send('POST', '/api/sign-out', cookie: id);
  expect(out.headers.value('set-cookie'), startsWith('__Host-session=; Path=/; Max-Age=0;'));
  expect((await send('GET', '/api/notes', cookie: id)).status, 401);
});

test('a write from a page of another site gets 403, and the notes API gets no call', () async {
  final id = await signIn();
  final calls = upstream.calls.length;
  final write = await send(
    'POST',
    '/api/notes',
    cookie: id,
    json: {'text': 'Send money'},
    headers: {'sec-fetch-site': 'cross-site', 'origin': 'https://evil.example'},
  );
  expect((write.status, codeOf(write)), (403, 'cadence.cross_site_request'));
  expect(upstream.calls, hasLength(calls));
});

test('a 503 of the notes API is a 503 of the BFF, with Retry-After', () async {
  final id = await signIn();
  upstream.failWith = 503;
  final read = await send('GET', '/api/notes', cookie: id);
  expect((read.status, read.headers.value('retry-after')), (503, '5'));
});

test('the front end: index.html for each page of the app, and a hashed asset for a year', () async {
  final page = await send('GET', '/notes/nte_1');
  expect(page.status, 200);
  expect(page.body, contains('<main id="notes">'));
  expect(page.headers.value('content-security-policy'), contains("connect-src 'self'"));
  final asset = await send('GET', '/app.3f9a1c2b.js');
  expect((asset.status, asset.headers.value('cache-control')), (200, StaticFiles.immutable));
  expect((await send('GET', '/missing.js')).status, 404);
});
```

The recipe also tests that a new sign-in replaces the old session, and that a wrong password gets `401`.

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

## Variations

- **Sessions in a database.** Each instance of the app has its own memory, so a restart signs each browser out.
  Use `PgSessionStore` of `cadence_sql`, `SqliteSessionStore` of `cadence_sqlite` or `DynamoSessionStore` of
  `cadence_aws` (see [Browser sessions](../guides/authentication.md#browser-sessions)).
- **OpenID Connect.** Do the code flow in the sign-in with your client, and keep the tokens of the provider in the
  session. A callback with `response_mode=form_post` needs `CrossSiteWrites(exempt:)`.
- **A CDN.** Serve the files of `public/` from a CDN, and keep only `/api` in the app.
- **Another client.** Implement `NotesApi` with the `HttpClient` of `dart:io`, or with treble through
  `cadence_treble`.

## Limits

- cadence gives no HTTP client and no OAuth or OpenID Connect flow.
- The BFF does not refresh an upstream token. If the upstream service answers `401` for an old token, the call gives
  `502`. Put `401` in `accept`, and get a new token or end the session.
- A breaker keeps its state in the process. Each instance of the BFF opens its own breaker.
- A cross-site check trusts `Sec-Fetch-Site` and `Origin`. There is no double-submit token.

## See also

- [Browser sessions](../guides/authentication.md#browser-sessions): the cookie, the stores and the time limits.
- [Outbound calls](../guides/outbound-calls.md), [Cookies](../guides/cookies.md) and
  [Static files](../guides/static-files.md).
