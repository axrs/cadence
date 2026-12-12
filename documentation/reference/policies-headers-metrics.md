# Policies, headers and metrics

The defaults of each policy, each header that cadence reads or writes, and each standard metric. `tool/gen_reference.dart` writes this page from the code. Do not change it. This page describes cadence 0.1, a pre-release.

## Policies

Each setting is a parameter of the constructor. A setting with no default is required, or `null`.

### `SystemPolicy`

| Setting | Default | What it is |
|---|---|---|
| `isServiceAvailable` | None | Tells if the service is available, or `null` if the service is always available. |
| `knownMethods` | `standardMethods` | The methods that the server knows. |
| `allowTrace` | `false` | Whether a route can answer `TRACE`. |
| `strictAccept` | `false` | Whether a request that no codec can answer for its `Accept` header gets `406`. |
| `trustRequestIdHeader` | `false` | Whether the app takes the request id from the header `X-Request-Id` of the request. |

### `SecurityPolicy`

| Setting | Default | What it is |
|---|---|---|
| `headers` | `SecureHeaders.api()` | The security headers of each response. |
| `limits` | `RequestLimits.standard()` | The limits of each request. |
| `problems` | `ProblemExposure.public` | How much detail a problem shows about an internal issue. |
| `environment` | `Environment.fromRuntime` | Where the app runs. |
| `cors` | None | The CORS settings, or `null` for no CORS. |
| `crossSite` | `CrossSiteWrites()` | The check of a write from another site, for an endpoint that authenticates with a cookie. |

### `RequestLimits`

| Setting | Default | What it is |
|---|---|---|
| `uriLength` | `8 * 1024` | The maximum length of the path and the query, in characters of their encoded form. |
| `headerBytes` | `16 * 1024` | The maximum size of all headers, in bytes. |
| `bodyBytes` | `1024 * 1024` | The maximum size of a request body, in bytes, for an endpoint with no `Endpoint.maxBodyBytes`. |
| `queryParameters` | `100` | The maximum number of query parameters. |
| `depth` | `32` | The maximum depth of the decoded Data of a body. |
| `keysPerObject` | `256` | The maximum number of keys in an object or a map. |
| `itemsPerList` | `10000` | The maximum number of items in a list. |
| `issues` | `100` | The maximum number of issues. |
| `timeouts` | `.standard` | The time limits of a request, for each field that `Endpoint.timeouts` does not give. |
| `inFlight` | None | The maximum number of requests in flight in this process, or `null` for no limit. |
| `inFlightRetryAfter` | `Duration(seconds: 1)` | The value of `Retry-After` for a request that `inFlight` refused. |
| `allowDotSegments` | `false` | Whether the engine accepts a path with a dot segment, for all routes. |
| `sockets` | `SocketLimits()` | The limits of the WebSocket connections. |

### `Cors`

| Setting | Default | What it is |
|---|---|---|
| `origins` | None | The origins that can call the app, for example `https://shop.example`. |
| `credentials` | `false` | Whether a browser sends cookies and credentials to the app. |
| `allowHeaders` | `defaultAllowHeaders` | The request headers that a browser can send, in lower case. |
| `exposeHeaders` | `defaultExposeHeaders` | The response headers that a script can read, in lower case. |
| `maxAge` | `Duration(hours: 1)` | How long a browser can keep the answer to a preflight. |

### `VersionPolicy`

| Setting | Default | What it is |
|---|---|---|
| `scheme` | None | How the app names its versions. |
| `versions` | None | The versions of the app, with their dates. |
| `sources` | `[VersionSource.path(), VersionSource.header('api-version')]` | Where a request gives its version. |
| `whenMissing` | `MissingVersion.use(ApiVersion.major(1))` | What to do when a request gives no version. |
| `echoHeader` | `'api-version'` | The name of the header that gives the version in each response, or `null` for no header. |

### `PagingPolicy`

| Setting | Default | What it is |
|---|---|---|
| `keys` | None | The secret keys. |
| `expiry` | `Duration(hours: 24)` | The time that a cursor stays valid. |

### `IdempotencyPolicy`

| Setting | Default | What it is |
|---|---|---|
| `acceptBareToken` | `true` | Whether the engine accepts a key with no quotes, for example `Idempotency-Key: 8e03978e-…`. |
| `lease` | `Duration(minutes: 1)` | The maximum time of a claim on a key. |
| `requireDeclaration` | `true` | Whether each `POST` and each `PATCH` endpoint must declare its idempotency. |

### `RetryPolicy`

| Setting | Default | What it is |
|---|---|---|
| `maxAttempts` | `3` | The maximum number of attempts, also the first attempt. |
| `backoff` | `Backoff.exponential(first: Duration(milliseconds: 20), max: Duration(milliseconds: 200))` | The wait before each retry. |

### `WorkOptions`

| Setting | Default | What it is |
|---|---|---|
| `scope` | None | When the engine begins the work, or `null` for the next level. |
| `isolation` | None | The isolation level of the transaction, or `null` for the next level. |
| `readOnly` | None | Whether the work refuses writes, or `null` for the next level. |
| `timeout` | None | The time limit of the statements of the work, or `null` for the next level. |

### `RelayOptions`

| Setting | Default | What it is |
|---|---|---|
| `wake` | None | The signal that an entry committed, or `null`. |
| `idle` | `Duration(seconds: 2)` | How long the relay waits after a batch with no entries, or after a failed claim. |
| `batch` | `50` | The maximum number of entries in one claim. |
| `lease` | `Duration(minutes: 2)` | How long a claim holds an entry. |
| `eagerGrace` | `Duration(seconds: 30)` | How long the relay waits before it claims an eager entry. |
| `retry` | `OutboxRelay.defaultRetry` | The attempts and the backoff for an effect route that has no `retry` of its own. |

### `LogPolicy`

| Setting | Default | What it is |
|---|---|---|
| `outputs` | `[LogOutput()]` | The places that get the lines of the log. |
| `summary` | `true` | Whether the app writes one summary line for each request. |
| `logBadRequests` | `false` | Whether the summary line of a `400` or a `422` has the level `warn`. |

### `Observability`

| Setting | Default | What it is |
|---|---|---|
| `logs` | `LogPolicy.json()` | How the app writes its logs. |
| `redaction` | `Redaction.standard()` | The rule that removes secrets from values before any sink gets them. |
| `metrics` | `MetricExport.none()` | The export that gets the standard metrics of each request. |
| `spans` | `SpanExport.none()` | The export that gets the spans of each request: the server span and one span for each phase. |
| `traces` | `TracePolicy.none()` | Where the app keeps the traces of its requests, and which traces it keeps. |

### `TracePolicy`

| Setting | Default | What it is |
|---|---|---|
| `store` | None | The store of the traces, or `null` if the app keeps no trace. |
| `keep` | `TraceSampling.standard()` | The rules that choose the traces, or `null` if the app keeps no trace. |

## Headers

| Header | Direction | What it does |
|---|---|---|
| `accept` | Request | Chooses the codec of the response. `406` only with `SystemPolicy.strictAccept` |
| `accept-ranges` | Response | `bytes` on a `RawPayload` with a length and a strong tag: it accepts `Range` |
| `accept-encoding` | Request | Chooses the compression of `CompressionInterceptor`, or a copy of `StaticFiles(precompressed:)` |
| `accept-language` | Request | Chooses the language of the messages of the issues |
| `access-control-allow-credentials` | Response | CORS: `Cors.allow(credentials: true)` |
| `access-control-allow-headers` | Response | CORS: the answer to a preflight, from `Cors.allowHeaders` |
| `access-control-allow-methods` | Response | CORS: the answer to a preflight, the methods of the path |
| `access-control-allow-origin` | Response | CORS: the origin, when `Cors.origins` allows it |
| `access-control-expose-headers` | Response | CORS: the headers that a script can read, from `Cors.exposeHeaders` |
| `access-control-max-age` | Response | CORS: how long a browser keeps a preflight, from `Cors.maxAge` |
| `access-control-request-method` | Request | CORS: the method of a preflight |
| `allow` | Response | The methods of the path, with `405` and with `OPTIONS` |
| `api-version` | Both | The API version of the request, and the version of the response. See `VersionPolicy` |
| `authorization` | Request | The credentials for the `Authenticator` |
| `cache-control` | Response | From the `CachePolicy` of the endpoint. `no-store` for an authenticated response |
| `cadence-debug` | Request | A signed value that keeps the trace of the request. An app with a namespace reads `<namespace>-debug`. See `DebugHeader` |
| `content-encoding` | Response | The compression of `CompressionInterceptor`, or the coding of a copy of a static file |
| `content-language` | Response | The language of the messages of a problem |
| `connection` | Response | `close` after a `408`: the client did not send the whole body |
| `content-range` | Response | The range of a `206` or of each part of a list, or `bytes */<size>` with `416` |
| `content-security-policy` | Response | From `SecurityPolicy` |
| `content-type` | Both | The codec of the body |
| `cookie` | Request | The cookies of the request. The redaction removes it from the logs |
| `cross-origin-opener-policy` | Response | From `SecurityPolicy` |
| `cross-origin-resource-policy` | Response | From `SecurityPolicy` |
| `deprecation` | Response | The endpoint, a field or the version is deprecated |
| `etag` | Response | The entity tag of a resource |
| `host` | Request | The dev tools accept only `localhost`, `127.0.0.1` or `[::1]`, against DNS rebinding |
| `idempotency-key` | Request | The key of `Endpoint.idempotency`. `IdempotencyPolicy` can change the name |
| `idempotent-replayed` | Response | The response is a replay of an earlier response |
| `last-event-id` | Request | The id of the last Server-Sent Event that a browser read. `RequestContext.lastEventId` |
| `if-match` | Request | A precondition on the entity tag. `412` if it does not agree |
| `if-modified-since` | Request | A condition on the last change. `304` if no change |
| `if-none-match` | Request | A condition on the entity tag. `304` or `412` if it agrees |
| `if-range` | Request | A condition on `Range`: the strong tag or the `Last-Modified` date of the body |
| `if-unmodified-since` | Request | A precondition on the last change. `412` after a later change |
| `last-modified` | Response | The time of the last change of a resource |
| `link` | Response | The links of a page of a list, for example `rel="next"` |
| `location` | Response | The URL of a new resource, or of a redirect |
| `origin` | Request | CORS: the origin of a browser request |
| `range` | Request | Ranges of bytes of a `RawPayload`: `206`, `multipart/byteranges` for a list, `416` out of the body |
| `ratelimit` | Response | The remaining requests of the rate limit |
| `ratelimit-policy` | Response | The policies of the rate limits of the endpoint |
| `referrer-policy` | Response | From `SecurityPolicy` |
| `retry-after` | Response | When to try again, with `429` or `503` |
| `sec-fetch-site` | Request | The dev tools refuse `cross-site`, so a page of another site cannot call them |
| `set-cookie` | Response | One header for each cookie of `Reply.cookie`, from `SetCookie` |
| `strict-transport-security` | Response | HSTS, for an HTTPS request to a host that is not local |
| `sunset` | Response | The date after which the version or the field stops |
| `traceparent` | Request | The W3C trace of the caller. The spans of the request join it |
| `tracestate` | Request | The W3C data of the vendors of the trace. `ctx.trace` keeps it for the outbound calls |
| `upgrade` | Request | `websocket` opens a socket endpoint. A `GET` with no upgrade gets `426` |
| `vary` | Response | The request headers that changed the response |
| `www-authenticate` | Response | The scheme of the authentication, with `401` |
| `x-content-type-options` | Response | From `SecurityPolicy` |
| `x-request-id` | Both | The id of the request. The engine takes it only with `trustRequestIdHeader` |

## Standard metrics

Give a `MetricExport` to `Observability(metrics:)`, and the app records these metrics for each request. See [metrics and health](../operations/metrics-and-health.md).

| Metric | Dimensions | What it measures | `StandardMetrics` |
|---|---|---|---|
| `http.server.request.duration` | `method`, `route`, `status`, `version` | The duration of each request, a histogram in milliseconds. | `duration` |
| `http.client.request.duration` | `method`, `service`, `status` | The duration of each call to another system with `ctx.outbound`, a histogram in milliseconds. | `clientDuration` |
| `cadence.issues` | `code`, `source`, `status` | The issues of the node that decided the status, a counter. | `issues` |
| `cadence.settle` | `outcome`, `policy` | The result of the unit of work of a request with a route, a counter. | `settle` |
| `cadence.work.retries` | `endpoint` | The number of times that the engine ran a request again, a counter. | `retries` |
| `cadence.effects` | `type`, `mode`, `outcome` | The recorded effects and their deliveries, a counter. | `effects` |
| `cadence.idempotency` | `endpoint`, `outcome` | The requests with an idempotency key, a counter. | `idempotency` |
| `cadence.rate_limited` | `endpoint`, `policy` | The requests that a rate limit or a quota refused, a counter. | `rateLimited` |
| `cadence.rate_limit.in_flight` | `endpoint`, `policy` | The requests in flight for a `concurrent` rate limit, a gauge. | `inFlight` |
| `cadence.server.in_flight` |  | The requests in flight in the process that `RequestLimits.inFlight` counts, a gauge. | `serverInFlight` |
| `cadence.version_used` | `endpoint`, `version` | The API version of each request with a route, a counter. | `versionUsed` |
| `cadence.deprecated_used` | `endpoint`, `field`, `version` | The uses of a deprecated field or version, a counter. | `deprecatedUsed` |
| `cadence.issues.undeclared` | `endpoint`, `code` | The issues that an endpoint gives and does not declare, a counter. | `undeclaredIssues` |
| `cadence.contract_violations` | `contract`, `direction` | The responses that do not agree with their contract, a counter. | `contractViolations` |
