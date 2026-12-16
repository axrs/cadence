# Security defaults, CORS and limits

Run with safe settings from the first request: security headers on each response, limits on each request, no
detail of an internal error in a response, and CORS only for the sites that you name.

## When to use it

Always: an app with no `security` gets `SecurityPolicy.strict()`. Read this page to know what the defaults do, to
allow a browser app with CORS, to change a limit, and to run with relaxed settings on a local machine.

## Setup

Start from the strict policy and change only what you need. Each change has a name, so a review can see it:

<!-- sample: ../samples/lib/guides/security.dart#policy -->
```dart
/// The security policy of the server: the strict defaults, CORS for the web app, and a smaller limit of the
/// query.
const serverSecurity = SecurityPolicy.strict(
  cors: Cors.allow(origins: {'https://notes.example', 'https://*.notes.example'}),
  limits: RequestLimits.standard(queryParameters: 20),
);
```

An endpoint can have its own body limit and time limit:

<!-- sample: ../samples/lib/guides/security.dart#endpoint -->
```dart
/// `POST /notes`. A note is short, so the body limit of this endpoint is 4 KB, and the time limit is 5 seconds.
const addNote = Endpoint<IncomingAddNote>.post(
  '/notes',
  name: 'AddNote',
  incoming: IncomingAddNote.contract,
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'a second note is harmless'),
  maxBodyBytes: 4 * 1024,
  timeouts: Timeouts(request: Duration(seconds: 5)),
  responses: {200: ResponseSpec.of(Note.contract)},
);
```

`cadence dev` gives the build function `SecurityPolicy.relaxed(environment: Environment.local)`. The relaxed
policy shows the causes of an internal error in the problem document, and sends no `Strict-Transport-Security`.
`App.build` fails if the relaxed policy runs in production.

## Response headers

The engine sets these headers on each response, also on a problem and a 304, and replaces a value that the handler
set:

| Header | Value |
|---|---|
| `X-Content-Type-Options` | `nosniff` |
| `Content-Security-Policy` | `default-src 'none'; frame-ancestors 'none'; base-uri 'none'` |
| `Referrer-Policy` | `no-referrer` |
| `Cross-Origin-Resource-Policy` | `same-origin` |
| `Cross-Origin-Opener-Policy` | `same-origin` |
| `Strict-Transport-Security` | `max-age=31536000; includeSubDomains`, only for HTTPS, never for `localhost` |
| `Cache-Control` | `no-store` for an authenticated caller, unless the endpoint has a [cache policy](preconditions.md) |

It removes `Server` and `X-Powered-By`. An HTML page gets a `Content-Security-Policy` that allows its own
resources. Each server of cadence clears the default headers of `dart:io` (`X-Frame-Options`, `X-XSS-Protection`), so
a response has the same security headers on each runtime.

## CORS

CORS is off by default: an API for mobile apps and servers does not need it. `Cors.allow` names the sites:

| Rule | Result |
|---|---|
| `origins: {'https://*.notes.example'}` | Each subdomain, with the same scheme and port. Not `https://notes.example` itself |
| `origins: {'*'}` with `credentials: true` | `App.build` fails |
| The origin `null` | Never allowed |
| An allowed origin | `Access-Control-Allow-Origin` is that origin, never `*` with credentials |
| A preflight `OPTIONS` | The engine answers it with the real methods of the route, before rate limits |

`exposeHeaders` defaults to the headers that cadence sends, so a script can read `ETag`, `Location`, the rate
limits and the deprecation headers. `maxAge` defaults to one hour.

A CORS origin with `credentials: true` can also write with the cookies of a user. The engine refuses each other
origin for such a write (see [Writes from another site](authentication.md#writes-from-another-site)).

## Request limits

The engine refuses a request over a limit before the handler runs:

| Limit | `RequestLimits` field | Default | Response |
|---|---|---|---|
| The length of the URI | `uriLength` | 8 KB | 414 |
| All the headers | `headerBytes` | 16 KB | 431 |
| The body | `bodyBytes`, or `Endpoint.maxBodyBytes` | 1 MB | 413 |
| The depth of the body | `depth` | 32 | 400 `cadence.too_deep` |
| Keys in one object | `keysPerObject`, and `maxKeysPerObject` of each codec | 256 | 422 `cadence.too_large`. The codec refuses the body first, with no pointer (see [Codecs](codecs.md#issues-and-statuses)) |
| Items in one list | `itemsPerList` | 10 000 | 422 `cadence.too_large` |
| Query parameters | `queryParameters` | 100 | 422 `cadence.too_large` at `/query` |
| Issues in one response | `issues` | 100 | The parse stops, and adds `cadence.too_many_issues` |
| The time of a request | `timeouts.request`, or `Endpoint.timeouts` | 30 seconds | 504 `cadence.deadline_exceeded`, and the work rolls back |
| A pause in the body | `timeouts.bodyIdle`, or `Endpoint.timeouts` | 30 seconds | 408 `cadence.request_timed_out`, and the server closes the connection |
| A client that does not read the response | `timeouts.write`, or `Endpoint.timeouts` | 30 seconds | The server closes the connection. The status is already sent. Only shelf, `cadence_server`, relic and `CadenceHost` of dart_frog |
| A kept-alive connection with no request | `ServerTimeouts.idle` of `serveShelf`, `serveCadence`, `serveRelic` or `CadenceHost.run` | 60 seconds | The server closes the connection after one to two times the limit |
| The requests in flight in the process | `inFlight` | `null`: no limit | 503 `cadence.unavailable` with `Retry-After` (`inFlightRetryAfter`, 1 second) |
| A dot segment in the path | `allowDotSegments` | `false`: refused | 400 `cadence.malformed` at `/path`. See [Dot segments](#dot-segments) |

On AWS Lambda the deadline of the invocation comes first if it is earlier.

## Load shedding

`RequestLimits.inFlight` protects a process that is full. Each request that matches a route counts, from the
route to the end of its response. When the process has `inFlight` requests, the `is_overloaded` node refuses the
next one at once, before the interceptors and the unit of work begin, with 503 and `Retry-After`. There is no
queue: a load balancer or a client sends the request again, maybe to another instance.

```dart
App.build(
  security: SecurityPolicy.strict(limits: RequestLimits.standard(inFlight: 200)),
  …,
);
```

- The admin routes are not counted and never refused, so `GET /_admin/health` still answers on a full process.
  Give `Route.of(…, neverShed: true)` to a health check of your own.
- A request keeps its slot until the response ends: also after an issue, an exception or a timeout. A streamed
  body keeps it until the client reads the stream to its end or closes the connection.
- A request with no route (404, 405) and a preflight are not counted.
- Each process counts its own requests. The gauge `cadence.server.in_flight` gives the count.
- `App.build` fails for an `inFlight` less than 1 and for an `inFlightRetryAfter` that is not longer than 0.

For one slow endpoint, use a [concurrent rate limit](rate-limits.md#requests-in-flight) in place of a limit for the
whole process.

## Dot segments

A path such as `/files/.../admin` or `/files/..%5Cadmin` can reach a different file or route than the client shows:
a proxy, a store or a Windows server can read the dots as the parent folder. The router of cadence matches segments
as text, so it does not see the danger. The engine refuses such a path, under `SecurityPolicy.strict()` and
`SecurityPolicy.relaxed()`.

A dot segment is a segment of the path that has only dots. The `has_dot_segments` node finds:

- `...`, `....` and more dots. Microsoft IIS reads `...` as a parent folder.
- An encoded dot: `%2e%2e%2e` or `%2E.%2e`.
- A dot segment next to a backslash or a slash in a segment: `..%5Cadmin`, `%5c..` or `..%2Fadmin`.

`a..b`, `file.txt` and `.well-known` are not dot segments.

Dart's `Uri` already removes `.` and `..` when the runtime parses the URI of the request, also in their encoded
forms such as `%2e%2e`, and it reads a backslash as a slash. Thus `/notes/../admin` reaches the engine as `/admin`,
on each runtime, and a route never sees `.` or `..`. API Gateway v1 also decodes the path before the function, so
on it `..%5Cadmin` becomes `../admin`, and the URI removes it too.

The node runs after the router and before the interceptors, the rate limits and the handler. The response is 400
with the issue `cadence.malformed` at `/path`, also when no route has the path (not 404) or the route does not have
the method (not 405). The trace shows the node only when the path has a dot segment.

A route that sends a path to another system as it is can accept dot segments with `allowDotSegments`. Every other
route still refuses them:

<!-- sample: ../samples/lib/guides/security.dart#dot-segments -->
```dart
/// `GET /objects/:key`. The key of an object in a store, sent to the store as it is. A key can be `...`.
const getObject = Endpoint<String>.get(
  '/objects/:key',
  name: 'GetObject',
  incoming: RequestContract<String>(name: 'IncomingGetObject', read: _readKey),
  authentication: .none,
  responses: {200: ResponseSpec.of(Note.contract)},
);

/// Gives the object of the key. This sample gives the key in a note.
Future<Reply> _getObject(String key, RequestContext ctx, NotesDeps deps) async =>
    Reply.ok(Note.contract.of(Note('the object $key')));

/// The route of the objects. Only this route accepts a path with a dot segment.
const objectRoute = Route<String, NotesDeps>.handle(getObject, _getObject, allowDotSegments: true);
```

The trace of a request on such a route shows `has_dot_segments` with the answer `skipped`. To turn the check off for
the whole app, give `RequestLimits.standard(allowDotSegments: true)`. `App.build` then gives a warning on each start,
and `expectSecureDefaults` fails the rule `dotSegments` on each route. Prefer the flag of the route.

## Timeouts

A service is a shared resource. A slow client can hold a connection, a worker and the memory of its request. The
timeouts limit that time. Each limit has a default, so a service is safe with no configuration.

| What waits | Option | Default | What happens |
|---|---|---|---|
| The engine, for the whole request | `Timeouts.request` | 30 seconds | `504`. The work of the request rolls back |
| The engine, for the next part of the body | `Timeouts.bodyIdle` | 30 seconds | `408` and `Connection: close` |
| The server, for the client to read the response | `Timeouts.write` | 30 seconds | The server closes the connection |
| The server, for the next request on a kept-alive connection | `ServerTimeouts.idle` | 60 seconds | The server closes the connection |

The first three are in `RequestLimits.timeouts` for the service:

<!-- sample: ../samples/lib/guides/shared_service.dart#service -->
```dart
/// The policy of a shared service. A request has 10 seconds, and the body can stop for 5 seconds. One write of the
/// response can wait 10 seconds for the client.
static const security = SecurityPolicy.strict(
  limits: RequestLimits.standard(
    timeouts: Timeouts(
      request: Duration(seconds: 10),
      bodyIdle: Duration(seconds: 5),
      write: Duration(seconds: 10),
    ),
  ),
);
```

An endpoint can give its own times in `Endpoint.timeouts`. A time that the endpoint does not set comes from the
service, and a time that the service does not set is the default:

<!-- sample: ../samples/lib/guides/shared_service.dart#endpoint -->
```dart
/// `POST /notes/import`. An import is large and can come from a slow network, so it has more time than the
/// service. The `write` time is `null`, so the endpoint uses the time of the service.
static const importNotes = Endpoint.post(
  '/notes/import',
  name: 'ImportNotes',
  incoming: IncomingAddNote.contract,
  authentication: .none,
  idempotency: Idempotency.notApplicable(reason: 'the import replaces the notes'),
  maxBodyBytes: 10 * 1024 * 1024,
  timeouts: Timeouts(request: Duration(minutes: 2), bodyIdle: Duration(seconds: 30)),
  responses: {200: ResponseSpec.of(Note.contract)},
);
```

`cadence routes --json` shows the times of each endpoint that has its own. `RequestLimits.timeoutsOf` gives the
times that apply to an endpoint, for a test.

The idle time is a setting of the server, not of the app. Give it to `serveShelf`, `startShelf`, `serveCadence`,
`ServerWorker.start`, `serveRelic`, `startRelic`, or `run` and `serve` of `CadenceHost` on dart_frog:

<!-- sample: ../samples/lib/guides/shared_service.dart#server -->
```dart
/// Serves the app that [build] makes. A kept-alive connection closes after 75 seconds with no request. This time is
/// longer than the idle time of the load balancer, 60 seconds.
Future<void> serveWithTimeouts<R, D>(Future<Checked<App<R, D>>> Function() build) =>
    serveShelf(build, timeouts: const ServerTimeouts(idle: Duration(seconds: 75)));
```

Behind a load balancer, make the idle time of the server longer than the idle time of the load balancer. Else the
server can close a connection when the load balancer sends a request on it, and the client gets a `502`.

Where each timeout applies:

| Runtime | `request` | `bodyIdle` | `write` | `idle` |
|---|---|---|---|---|
| shelf, `cadence_server`, relic | Yes | Yes | Yes | Yes |
| dart_frog with `CadenceHost.run` | Yes | Yes | Yes | Yes |
| dart_frog with its own `serve` | Yes | Yes | No | No. Set it on the server of dart_frog |
| AWS Lambda | Yes, or the deadline of the invocation if it is earlier | No. Lambda gets the whole body | No | No |

A `write` time closes the connection. The status and the headers are already sent, so the client sees a body that
is not complete. On relic, the last bytes of a response have no limit, because relic writes the end of the response.

## Options

| Option | Default | What it does |
|---|---|---|
| `headers` | `SecureHeaders.api()` | The headers above. `hsts` and `hstsMaxAge` change HSTS |
| `limits` | `RequestLimits.standard()` | The limits above |
| `problems` | `ProblemExposure.public` | A problem shows `cadence.internal` and the request id only |
| `environment` | `Environment.fromRuntime` | The adapter tells the environment. Unknown counts as production |
| `cors` | `null` | No CORS |
| `crossSite` | `CrossSiteWrites()` | Refuses a write from another site to an endpoint whose authenticator reads a cookie. See [Writes from another site](authentication.md#writes-from-another-site) |

## Issues and statuses

| Issue or status | When |
|---|---|
| 400 `cadence.too_deep` | The body is nested deeper than `depth` |
| 408 `cadence.request_timed_out` | The client stopped in the body for longer than `bodyIdle` |
| 413 | The body is larger than its limit |
| 414, 431 | The URI or the headers are too large |
| 422 `cadence.too_large` | Too many query parameters, keys or items |
| 400 `cadence.malformed` at `/path` | The path has a dot segment, and the route does not accept it |
| 403 `cadence.cross_site_request` | A write from another site to an endpoint that authenticates with a cookie |
| 500 `cadence.internal` | An internal error. The causes are only in the trace and the logs |
| 503 `cadence.unavailable` | The process has `RequestLimits.inFlight` requests in flight. The response has `Retry-After` |
| 504 `cadence.deadline_exceeded` | The request took longer than its timeout |

`App.build` fails for `origins: {'*'}` with credentials, for an origin or an exempt endpoint of `crossSite` that is
not correct, for `CachePolicy.public` on an endpoint that requires
authentication, and for the relaxed policy or `ProblemExposure.internal` in production.

## Tests

`expectSecureDefaults` sends a request to each route and checks the headers, `no-store`, internal errors, CORS, the
limits and the dot segments. For the rule `dotSegments`, it puts `...` and `..%5Cx` in the path of each route with
no `Route.allowDotSegments`, and expects 400 at `has_dot_segments`:

<!-- sample: ../samples/test/security_test.dart#test -->
```dart
void main() {
  final app = MkApp<NotesDeps>(
    routes: securedRoutes,
    deps: (notes: NoteStore({'nte_1': const Note('Buy milk')})),
    work: const UnitOfWork.none(reason: 'the notes are in memory'),
    security: serverSecurity,
  );

  test('each route keeps the secure defaults', () => expectSecureDefaults(app));

  test('each response has the security headers', () async {
    final res = await app.send(MkRequest.get('/notes/nte_1'));
    expect(res, hasHeader('x-content-type-options', ['nosniff']));
    expect(res, hasHeader('content-security-policy', [contains("default-src 'none'")]));
  });

  test('the web app can call the API, and another site cannot', () async {
    final allowed = await app.send(MkRequest.get('/notes/nte_1').header('origin', 'https://admin.notes.example'));
    expect(allowed, hasHeader('access-control-allow-origin', ['https://admin.notes.example']));
    final other = await app.send(MkRequest.get('/notes/nte_1').header('origin', 'https://evil.example'));
    expect(other.headers.first('access-control-allow-origin'), isNull);
  });

  test('a body over the limit of the endpoint gets 413, before the handler runs', () async {
    final res = await app.send(MkRequest.post('/notes', data: {'text': 'x' * 5000}));
    expect(res, hasProblem(status: 413));
  });

  test('a query with more than 20 parameters is refused', () async {
    var request = MkRequest.get('/notes/nte_1');
    for (var i = 0; i < 21; i++) {
      request = request.query('p$i', 'x');
    }
    final res = await app.send(request);
    expect(res, hasIssue(code: 'cadence.too_large', pointer: '/query'));
    expect(res, hasProblem(status: 422));
  });

  test('App.build refuses a policy that is not safe', () {
    final root = (notes: NoteStore({}));
    const any = SecurityPolicy.strict(cors: Cors.allow(origins: {'*'}, credentials: true));
    expect(buildSecuredApp(root, security: any), isA<Fail<Object?>>());
    const relaxed = SecurityPolicy.relaxed(environment: .production);
    expect(buildSecuredApp(root, security: relaxed), isA<Fail<Object?>>());
  });
}
```

If a route breaks a rule on purpose, give its name in `allow`, for example
`allow: {SecureRule.publicDocs: {'GetOpenApiDocument', 'GetOpenApiViewer'}}`.

## Limits

- cadence does not end TLS. The runtime or a proxy in front of it does.
- The limits protect the parse. A handler that reads a large file from a store has no limit from cadence.

## Check these defaults

Three defaults can expose a secret if you do not know them. The security audit of 2026-12-10 found them. Each one
needs a decision from you.

### A problem sends back the value that broke a rule

If a field of the body, the path or the query breaks its rule, the issue in the problem has `received`: the value
that the client sent. This is true in production also. Only a header and a cookie never have it.

```json
{"code": "cadence.too_small", "pointer": "/body/password", "received": "hunter2-sec"}
```

The client sent the value, so the client sees nothing new. But other systems keep problem documents: the developer
tools of a browser, the error tracker of a client, the log of an API gateway, a support ticket. A password, a card
number or a token then goes into a system that does not protect secrets.

> **Warning:** Wrap each field that holds a secret in `SensitiveField`, for example
> `SensitiveField(TextRule(minLength: 12))` for a password. Its issues then have no `received` in the problem, the
> log or the trace. Do this for passwords, PINs, tokens, keys, card numbers and security codes.

A rule around a sensitive field also keeps the value out. The issue of a `Refined` rule, for example a check that a
password and its confirmation agree, and a duplicate of a `Many` with `unique` or `uniqueBy`, record no map or list.
They keep only the length of a value of a `SensitiveField`.

### The logs keep the value of a query parameter with a name that is not on the list

The redaction removes the value of the query parameters `token`, `code`, `signature` and `key`. It compares the
full name, so `access_token`, `id_token`, `api_key`, `client_secret` and `password` are **not** removed. An issue
on such a parameter puts its value in the logs and the traces.

> **Warning:** Add the name of each query parameter of the app that holds a secret:
> `Redaction.standard(extraQueryParams: {'access_token', 'api_key'})`. Do not give `queryParams:` or `headers:` for
> this: they replace the standard names. Better, do not put a secret in a query: a URL goes into the logs of
> proxies and into the history of a browser.

To remove a family of names, give a `NameMatcher`. `NameMatcher.exact`, `.prefix` and `.suffix` compare the name
with no attention to case, and `NameMatcher.custom` calls a function of yours:
`Redaction.standard(queryParamMatchers: [NameMatcher.suffix('_token'), NameMatcher.suffix('_key')])`. The
`headerMatchers` do the same for headers.

See [Logs](../operations/logs.md#redaction).

### A debug header works for each request until it expires

A signed `cadence-debug` value tells the app to keep the trace of the request. The value signs only its expiry
time. It is not bound to a customer, a path or a method. A person who gets a copy, for example from a shared
terminal or a screenshot, can make the app keep the traces of their own requests until it expires. They cannot
read a trace with it. The traces go to the trace store, after the redaction.

> **Warning:** Give a debug value to one person, for the shortest time that they need:
> `DebugHeader.sign(key, lifetime: const Duration(minutes: 5))`. The maximum is 15 minutes. Keep the debug keys
> with your other secrets. If a value leaks, change the key: each value of the old key then fails.

See [Traces](../operations/traces.md#the-debug-header).
