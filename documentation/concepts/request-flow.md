# The request flow

How the app answers a request: the phases of the decision diagram, the node that decides each status, the
interceptors, the settle step and the safety net.

## The idea

The engine does not run the handler first. It asks a fixed list of questions about the request, in a fixed order,
and each question can end the request with a status. The list follows the HTTP decision diagram of hyperrest, so
each status comes from one place.

- A **node** is one question, for example `is_method_allowed`. Each node has a name in traces, logs and metrics.
- A node gives an **answer**: `yes` or `no` for a question, `pass` or `fail` for a check, or `skipped` when the
  endpoint does not use it.
- A **phase** is a group of nodes. There are eight: system, request, accept, retrieve, precondition, process,
  response and settle.
- The **terminal node** is the node that decided the status. Each log line names it, for example
  `404 at route_matched`.
- The **trace**, a `DecisionTrace`, records each node that the engine visited, with its answer and its time.

```mermaid
flowchart TD
  Start(["RawRequest"]) --> SYS
  SYS["SYSTEM: available, limits, version, method, route, rate limit, Allow"] -- "503 414 431 400 501 404 429 405 204" --> End
  SYS --> IC["Interceptors, then the unit of work begins and makes D"]
  IC --> REQ["REQUEST: authentication, rate limit, body, contract, gates"]
  REQ -- "401 403 429 413 415 400 428 404 402" --> SET
  REQ --> ACC["ACCEPT: Accept, idempotency"]
  ACC -- "406 409 422, or the stored response" --> SET
  ACC --> RES{"ResourceHandler?"}
  RES -- no --> H["handle"]
  RES -- yes --> RET["RETRIEVE and PRECONDITION: load, If-Match, If-None-Match"]
  RET -- "404 30x 410 412 304" --> SET
  RET --> HF["handleFound or handleMissing"]
  H & HF --> RESP["RESPONSE: the Reply, the outgoing contract, the codec"]
  RESP --> SET["SETTLE: commit or roll back"]
  SET --> POST["Post steps: X-Request-Id, security headers, HEAD"]
  POST --> End(["RawResponse"])
```

## The phases

| Phase | Nodes | What decides | Statuses |
|---|---|---|---|
| System | `is_service_available`, `is_uri_too_long`, `are_headers_too_large`, `resolve_version`, `is_method_implemented`, `route_matched`, `is_rate_limited`, `is_method_options`, `is_method_trace`, `is_method_allowed`, `has_dot_segments`, `is_overloaded` | `SystemPolicy`, `RequestLimits`, `VersionPolicy`, the routes, `RateLimits` | 503, 414, 431, 400, 410, 501, 404, 429, 204, 405, 400, 503 |
| Request | `is_cross_site_write`, `is_authorized`, `is_feature_on`, `is_rate_limited`, `is_content_too_large`, `is_content_type_accepted`, `from_content`, `is_precondition_required`, `is_forbidden`, `is_paid` | `SecurityPolicy.crossSite`, `Endpoint.authentication` and the authenticator, the body limit, the codecs, the request contract, `ensureAuthorized`, `ensurePaid`, `Endpoint.flag` | 403, 401, 403, 404, 429, 413, 415, 400, 428, 404, 402 |
| Accept | `has_accept`, `accept_matches`, `has_accept_language`, `check_idempotency` | The codecs, the issue messages, `Endpoint.idempotency` | 406, 409, 422, or a replay |
| Retrieve | `missing`, `moved_permanently`, `moved_temporarily`, `gone_permanently` | `ResourceHandler.load` | 404, 301, 308, 302, 307, 410 |
| Precondition | `has_if_match`, `has_if_unmodified_since`, `has_if_none_match`, `has_if_modified_since` | The `etag` and `lastModified` of the resource | 412, 304 |
| Process | `handle`, `handle_missing`, `handle_found` | The handler | The status of its issues, or 504 after the deadline |
| Response | `is_done`, `see_other`, `has_multiple_choices`, `to_content` | The `Reply`, the outgoing contract, the codec | 202, 303, 300, 200, 201, 204 |
| Settle | `settle` | The unit of work and `commitWhen` | 500 if the commit fails |

Some nodes are not in the original diagram, for example `resolve_version`, `is_rate_limited`, `is_feature_on`, `is_cross_site_write`, `is_paid` and
`check_idempotency`. They have names in the same style. A node that the app does not configure is not in the trace:
an app with no rate limits has no `is_rate_limited`.

The [reference of the decision nodes](../reference/nodes.md) lists each node with its status and its hook.

Two orders matter:

- `is_forbidden` comes before `is_paid`. A caller who is not a member of a shop gets `404` or `403`, and does not
  learn the plan of the shop.
- The request contract reads the path, the query, the headers and the body together. A `400` lists every issue of
  every part, not only the first.

## A trace

This function lists the nodes of one request, with their answers:

<!-- sample: lib/concepts/request_flow.dart#path -->
```dart
/// Gives the nodes that the engine visited for one request, each with its answer, for example `route_matched: yes`.
Future<List<String>> pathOf(SimpleApp<NotesDeps> app, RawRequest request) async {
  final handled = await app.handle(request);
  return [
    for (final step in handled.trace.steps)
      if (step case NodeVisited(:final node, :final answer)) '${node.wireName}: ${answer.name}',
  ];
}
```

For `GET /notes/nte_1` on the app of [the architecture page](architecture.md), the note exists. The test of the
sample checks this list:

```text
is_service_available: yes
is_uri_too_long: no
are_headers_too_large: no
is_method_implemented: yes
route_matched: yes
is_method_options: no
is_method_trace: no
is_method_allowed: yes
is_authorized: skipped
is_content_too_large: no
is_content_type_accepted: skipped
from_content: pass
is_precondition_required: skipped
is_forbidden: pass
is_paid: pass
has_accept: yes
accept_matches: yes
has_accept_language: no
check_idempotency: skipped
handle: pass
is_done: yes
see_other: no
has_multiple_choices: no
to_content: pass
```

The status is 200, and the terminal node is `to_content`. For `GET /notes/nte_2` the path is the same up to
`handle: fail`, which gives 404. For `GET /notes`, no route has the path, so the trace stops at `route_matched: no`.

The `cadence dev` server keeps the traces, and its explorer shows them. In production, the sampling of the traces is
a setting; see the [operations](../operations/README.md) section.

## Interceptors

An interceptor runs around the rest of the request, for each request that has a route. It runs after
`is_method_allowed` and before the unit of work begins, so it sees the root `R` and not `D`. It can:

- call `next` one time, and change the response;
- give a different root to the rest of the request with `exchange.withRoot`, for example the database of a tenant;
- not call `next`, and answer alone. The trace then ends at `intercepted`.

<!-- sample: lib/concepts/request_flow.dart#interceptor -->
```dart
/// Adds the header `Server-Timing` with the time of the rest of the request.
///
/// The interceptor calls `next` one time. It does not throw.
final class TimingInterceptor<R> implements Interceptor<R> {
  /// Makes the interceptor.
  const TimingInterceptor();

  @override
  Future<RawResponse> intercept(Exchange<R> exchange, Next<R> next) async {
    final clock = Stopwatch()..start();
    final response = await next(exchange);
    return RawResponse(
      status: response.status,
      headers: response.headers.set('server-timing', 'app;dur=${clock.elapsedMilliseconds}'),
      body: response.body,
    );
  }
}

/// Builds the app of the notes with the [TimingInterceptor]. The first interceptor of the list is the outer one.
Checked<SimpleApp<NotesDeps>> buildTimedNotesApp(NotesDeps root) => App.build(
  routes: [Route.of(getNote, (deps) => GetNoteHandler(deps.notes))],
  root: root,
  work: const UnitOfWork.none(reason: 'the notes are in memory'),
  interceptors: const [TimingInterceptor()],
);
```

The trace has an `InterceptorRan` step for each interceptor, with its time and whether it called `next`. cadence has
two interceptors: `MetricsInterceptor` and `CompressionInterceptor`. The request id, the log line of each request,
CORS and the transactions are not interceptors: the engine owns them, because they also cover requests with no
route or must run inside the transaction.

## The settle step

After the response is decided, the settle step ends the unit of work:

- If `commitWhen` says yes, the engine adds the recorded effects to the outbox, completes the idempotency key, and
  commits. The default is `Commit.statusBelow(400)`. If one of these steps fails, the engine rolls back, and the
  response is a `500`.
- Else, the engine rolls back and drops the recorded effects.

The work after the response, for example the delivery of an effect, runs after the adapter sends the response.

## The post steps

Each response gets these steps, also a problem and the `500` of the safety net:

- `X-Request-Id` is the id of the request.
- The security headers of `SecurityPolicy` replace the same headers of the handler.
- A response to an authenticated caller gets `Cache-Control: no-store`.
- A response to `HEAD` has no body, but keeps its headers and the `Content-Length` of the `GET` body. A stream of
  unknown length has no `Content-Length`.

## The safety net

Code in cadence does not throw: it gives a `Fail`. If code throws, the safety net catches the exception, also the
error of a future that the code did not await:

- Before the response, the exception gives a `500` problem that shows only `cadence.internal`. The trace ends at
  `safety_net`.
- The log has the exception as an error, with `handler.threw` set to `true`.
- After the response, the exception does not change the response.

The safety net is for bugs. A handler that expects a failure gives `Reply.fail` with an issue.

## How it fits

- [The architecture](architecture.md): the app, the adapters, `R` and `D`.
- [`Checked` and issues](checked-and-issues.md): `Checked`, the issues and the status of a problem.
- [Units of work](units-of-work.md): units of work and effects.

## Where to use it

- The [guides](../guides/README.md) set up the nodes one at a time: authentication, rate limits, idempotency and
  preconditions.
- The [testing](../testing/README.md) section reads the trace of a request in a test.
