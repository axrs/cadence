# Decision nodes

Each node of the decision diagram, and each step that cadence adds to it, in the order of the engine. `tool/gen_reference.dart` writes this page from the code. Do not change it. This page describes cadence 0.1, a pre-release.

The wire name is the name in traces, logs and metrics, for example the `terminalNode` of a summary line. The hook is the declaration of the app that controls the node. See [the request flow](../concepts/request-flow.md).

## `Phase.system`

| Wire name | `Node` | What it asks, and its status | Hook |
|---|---|---|---|
| `is_service_available` | `isServiceAvailable` | Is the service available? If not, 503. | `SystemPolicy.isServiceAvailable`, and the `begin` of the unit of work |
| `is_uri_too_long` | `isUriTooLong` | Is the URI too long? If yes, 414. | `RequestLimits.uriLength` |
| `are_headers_too_large` | `areHeadersTooLarge` | Are the headers too large? If yes, 431. | `RequestLimits.headerBytes` |
| `resolve_version` | `resolveVersion` | Which version of the API does the request use? Not in the diagram. 400, 410 or 422. | `VersionPolicy` |
| `is_method_implemented` | `isMethodImplemented` | Does the server know the method? If not, 501. | `SystemPolicy.knownMethods` |
| `route_matched` | `routeMatched` | Does a route have the path of the request? If not, 404. The diagram calls it "route matched". | The routes of `App.build` |
| `is_rate_limited` | `isRateLimited` | Is the caller over a rate limit? Not in the diagram. 429. It runs before and after authentication. | `RateLimits` and `Endpoint.rateLimits` |
| `is_method_allowed` | `isMethodAllowed` | Does the route allow the method? If not, 405. | The routes of the path |
| `has_dot_segments` | `hasDotSegments` | Does the path have a dot segment, for example `..`? Not in the diagram. If yes and the route does not accept it, 400. | `RequestLimits.allowDotSegments`, and `Route.allowDotSegments` |
| `is_overloaded` | `isOverloaded` | Does the process have the most requests in flight that `RequestLimits.inFlight` allows? Not in the diagram. If yes, 503 with `Retry-After`. | `RequestLimits.inFlight`, and `Route.neverShed` |
| `is_method_options` | `isMethodOptions` | Is the method `OPTIONS`? If yes, 204. | The engine, and `SecurityPolicy.cors` |
| `is_method_trace` | `isMethodTrace` | Is the method `TRACE`? If yes and `TRACE` is off, 405. | `SystemPolicy.allowTrace` |
| `intercepted` | `intercepted` | Did an interceptor answer without the engine? An interceptor that does not call `next` gives the response. | An `Interceptor` that does not call `next` |

## `Phase.request`

| Wire name | `Node` | What it asks, and its status | Hook |
|---|---|---|---|
| `is_cross_site_write` | `isCrossSiteWrite` | Is the request a write from another site to an endpoint that authenticates with a cookie? Not in the diagram. If yes, 403. | `SecurityPolicy.crossSite` and an `Authenticator` that `ReadsCookies` |
| `is_authorized` | `isAuthorized` | Is the caller authenticated, with the correct scopes? If not, 401 or 403. | `Endpoint.authentication`, `Endpoint.access` and the `Authenticator` |
| `is_feature_on` | `isFeatureOn` | Is the feature flag of the endpoint on? Not in the diagram. If not, 404, as a route that is not there. | `Endpoint.flag` and `App.build(flags:)` |
| `is_content_too_large` | `isContentTooLarge` | Is the body too large? If yes, 413. | `Endpoint.maxBodyBytes`, else `RequestLimits.bodyBytes` |
| `is_content_type_accepted` | `isContentTypeAccepted` | Does the endpoint accept the media type of the body? If not, 415. | `Endpoint.consumes` and the codecs |
| `from_content` | `fromContent` | Can the request contract read the request? If not, 400 or 422. | `RequestContract.read` and the codec |
| `is_precondition_required` | `isPreconditionRequired` | Does the request have the precondition header that the endpoint needs? Not in the diagram. 428. | `Endpoint.preconditions` |
| `is_forbidden` | `isForbidden` | Is the caller forbidden? If yes, 403 or 404. | `ensureAuthorized` of the handler |
| `is_paid` | `isPaid` | Does the plan of the caller include the feature? Not in the diagram. After `is_forbidden`. 402. | `ensurePaid` of the handler |

## `Phase.accept`

| Wire name | `Node` | What it asks, and its status | Hook |
|---|---|---|---|
| `has_accept` | `hasAccept` | Does the request have an `Accept` header? | The codecs, and `SystemPolicy.strictAccept` |
| `accept_matches` | `acceptMatches` | Does a codec agree with the `Accept` header? If not, 406. | The codecs, and `SystemPolicy.strictAccept` |
| `check_idempotency` | `checkIdempotency` | Is the idempotency key fresh, a replay, in progress or reused? Not in the diagram. 409 or 422. | `Endpoint.idempotency` and the `IdempotencyStore` |
| `has_accept_language` | `hasAcceptLanguage` | Does the request have an `Accept-Language` header? It never gives 406. | The locale of `IssueMessages` |
| `has_accept_encoding` | `hasAcceptEncoding` | Does the request have an `Accept-Encoding` header? | `CompressionInterceptor` |

## `Phase.retrieve`

| Wire name | `Node` | What it asks, and its status | Hook |
|---|---|---|---|
| `missing` | `missing` | Is the resource missing? If yes, 404. | `ResourceHandler.load` |
| `moved_permanently` | `movedPermanently` | Did the resource move permanently? If yes, 301 or 308. | `ResourceHandler.load` |
| `moved_temporarily` | `movedTemporarily` | Did the resource move for a time? If yes, 302 or 307. | `ResourceHandler.load` |
| `gone_permanently` | `gonePermanently` | Is the resource gone? If yes, 410. | `ResourceHandler.load` |

## `Phase.precondition`

| Wire name | `Node` | What it asks, and its status | Hook |
|---|---|---|---|
| `has_if_match` | `hasIfMatch` | Does the request have `If-Match`? A mismatch gives 412. | The `etag` of the resource |
| `has_if_unmodified_since` | `hasIfUnmodifiedSince` | Does the request have `If-Unmodified-Since`? A later change gives 412. | The `lastModified` of the resource |
| `has_if_none_match` | `hasIfNoneMatch` | Does the request have `If-None-Match`? A match gives 304 or 412. | The `etag` of the resource |
| `has_if_modified_since` | `hasIfModifiedSince` | Does the request have `If-Modified-Since`? No change gives 304. | The `lastModified` of the resource |

## `Phase.process`

| Wire name | `Node` | What it asks, and its status | Hook |
|---|---|---|---|
| `handle` | `handle` | The handler of an endpoint without a resource. | `ActionHandler.handle` |
| `handle_missing` | `handleMissing` | The handler of a resource that is missing, for example a `PUT` that makes it. | `ResourceHandler.handleMissing` |
| `handle_found` | `handleFound` | The handler of a resource that exists. | `ResourceHandler.handleFound` |
| `safety_net` | `safetyNet` | Something threw, and the safety net made a 500. Not in the diagram. | The engine. It catches each exception |

## `Phase.response`

| Wire name | `Node` | What it asks, and its status | Hook |
|---|---|---|---|
| `is_done` | `isDone` | Is the work done? If not, 202. | `Reply.accepted` |
| `see_other` | `seeOther` | Must the client see a different resource? If yes, 303. | `Reply.seeOther` |
| `has_multiple_choices` | `hasMultipleChoices` | Are there more than one representation? If yes, 300. | `Reply.multipleChoices` |
| `to_content` | `toContent` | The encoding of the payload with the negotiated codec. 200, 201 or 204. | The negotiated codec and the response contract |

## `Phase.settle`

| Wire name | `Node` | What it asks, and its status | Hook |
|---|---|---|---|
| `settle` | `settle` | The commit or the rollback of the unit of work. Not in the diagram. 500 if the commit fails. | `App.build(work:, commitWhen:)` and the `OutboxStore` |
