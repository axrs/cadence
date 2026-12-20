# The cadence showcase

One app with a route for each feature of cadence. Each runtime serves the same app, built by `buildShowcaseApp`, so
each runtime must give the same responses.

- `showcase_contracts`: the endpoints and the bodies. It imports only `cadence_contract`.
- `showcase_service`: the handlers, the authenticator and `buildShowcaseApp`.

## The routes

Each path names its feature. The routes under `/nodes/` reach the terminal nodes of the decision diagram.

| Route | Node | Status |
|---|---|---|
| `GET /nodes/ok` | `to_content` | 200 |
| `POST /nodes/created` | `to_content` | 201 |
| `DELETE /nodes/no-content` | `to_content`, with no body | 204 |
| `POST /nodes/accepted` | `is_done` | 202 |
| `POST /nodes/see-other` | `see_other` | 303 |
| `GET /nodes/multiple-choices` | `has_multiple_choices` | 300 |
| `GET /nodes/resources/:id` | `missing`, `gone_permanently`, `moved_permanently`, `moved_temporarily`, `has_if_none_match` | 200, 404, 410, 301, 307, 304 |
| `PUT /nodes/resources/:id` | `is_precondition_required`, `has_if_match` | 428, 412, 204 |
| `GET /nodes/signed-in` | `is_authorized` (send `Authorization: Bearer usr_1`) | 401, 200 |
| `POST /nodes/body` | `is_content_too_large`, `is_content_type_accepted`, `from_content` | 413, 415, 400, 422, 200 |
| `GET /nodes/forbidden` | `is_forbidden` | 403 |
| `GET /nodes/payment-required` | `is_paid` | 402 |
| `POST /nodes/conflict` | `handle` | 409 |
| `GET /nodes/failure` | `safety_net` | 500 |
| `GET /nodes/timeout` | the deadline of the request | 504 |
| `GET /nodes/forward/:id` | `has_dot_segments`: the route has `Route.allowDotSegments`, so `/nodes/forward/...` gets 200 | 200 |

Each route also reaches the nodes of the system phase: an unknown path (404), a method that the route does not
have (405), `OPTIONS` (204), `TRACE` (405), a method that the server does not know (501), an `Accept` that no codec
makes (406), a long URI (414) and large headers (431). A path with a dot segment, for example `/nodes/.../admin`
or `/nodes/..%5Cadmin`, gets 400 at `has_dot_segments`, also when no route has the path. API Gateway v1 decodes the
path before the function, so the scenarios with `%5C` do not run on it.

## The formats

| Route | Feature |
|---|---|
| `GET /formats/version` | Versions: `/v1/…`, `/v2/…`, or `API-Version: 2`. A request with no version gets version 1, and an unknown version gives 400 |
| `GET /formats/codecs` | JSON, or CBOR with `Accept: application/cbor` |
| `GET /formats/compressed` | gzip with `Accept-Encoding: gzip`, for a body of 1,024 bytes or more |

CORS applies to each route: the origin `https://app.example` can call the showcase from a browser.

## The conventions

| Route | Feature |
|---|---|
| `POST /conventions/orders` | Idempotency: send `Idempotency-Key` (16 characters or more) and `Authorization: Bearer usr_1`. The same key and body give the stored response with `Idempotent-Replayed: true`; the same key with another body gives 422 |
| `GET /conventions/colours` | Pages: three colours on each page, sorted by name, with a signed cursor in `page.next` and a `Link` header |
| `GET /conventions/limited` | Rate limits: two requests in each minute for each IP address, then 429 with `Retry-After` |
| `GET /conventions/beta` | Feature flags: the flag `showcase-beta` turns the endpoint on. If it is off, 404 at `is_feature_on` |
| `GET /conventions/greeting` | Feature flags: the flag `warm-greeting` selects the branch of the handler. `RefreshedFlags` reads the flags of `ShowcaseFlagService` again each 30 seconds, in the background |

## The work around a request

| Route | Feature |
|---|---|
| `GET /pipeline/stream` | A stream: one item at a time, as NDJSON, a CBOR sequence, CSV or Server-Sent Events |
| `POST /pipeline/events` | An effect through the outbox. The engine delivers `NoteSaved` after the response |
| `GET /pipeline/events` | The titles of the delivered events |
| `POST /pipeline/jobs` | A job: the engine puts `CountLetters` in the queue after the commit |
| `GET /pipeline/jobs` | The number of jobs in the queue. No worker runs them in the showcase |
| `POST /uploads`, `GET /uploads/:uploadId`, `POST /uploads/:uploadId/complete` | The upload tickets of `cadence_uploads`, for the purpose `note-image` |

The showcase has no database. Its stores are in memory: `FakeIdempotencyStore`, `FakeOutboxStore`, `FakeJobStore`
and `FakeKeyset` of `cadence_test`, `FakeUploadStore` of `cadence_uploads`, and the default store of `RateLimits`.
The fake stores keep a log of each call, so do not run the showcase for a long time. A unit of work with an empty transaction joins them.

## The scenarios

`test/support/scenarios.dart` lists the scenarios: sequences of requests that each runtime must answer in the same
way. `test/golden/scenarios.json` holds the golden responses. The runner ignores the request id and the date, and
changes each cursor, upload id and time to a fixed mark.

| Test | Runtime |
|---|---|
| `scenarios_in_memory_test.dart` | `InMemoryAdapter` of `cadence_test`: the app with no transport |
| `scenarios_shelf_test.dart` | shelf on a local port, with a real HTTP connection |
| `scenarios_lambda_test.dart` | The Lambda events of API Gateway v1 and v2, Function URLs and a load balancer, through `LambdaRuntime` |
| `scenarios_compiled_bootstrap_test.dart` | A compiled bootstrap against `FakeRuntimeApiServer`. Set `CADENCE_BOOTSTRAP` to `host`, or to `linux-arm64` with Docker |
| `scenarios_dart_frog_test.dart` | dart_frog mode A (a file route for each path, with `cadenceFrog`) and mode B (`cadenceApp`) |
| `scenarios_server_test.dart` | `serveCadence` of `cadence_server` in a program with two workers, through the port of the supervisor |
| `scenarios_relic_test.dart` | relic on a local port with `startRelic`, with a real HTTP connection |

The headers that a transport adds, for example the `Date` of `dart:io`, are not compared.

`test/problem_guide_test.dart` checks that each example of [the guide to the problem format](../../documentation/guides/problem-details.md)
is a golden response. If you change a golden error response, change the guide too.

If you change a route, write the golden responses again, and read the change before you commit it:

```sh
SHOWCASE_UPDATE_GOLDENS=1 dart test test/scenarios_in_memory_test.dart
```
