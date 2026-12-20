# Changelog

## 1.0.0

- fix: keep the time of the authentication in the connection of a socket
- fix: add a limit for the open sockets of a server
- fix: limit the time of each message of a socket to the request timeout
- fix: use the work options and the retry policy for the messages of a socket
- fix: check freshAuth with the clock of the app
- fix: keep the order of the effects of one request in one millisecond
- fix: keep the slot of a timed-out request until its handler ends
- fix: answer 501 to a socket open through an adapter that cannot upgrade
- fix: read socket messages with the JSON codec and the contract policy
- fix: log the exception that a socket handler throws
- fix: roll back the work of a socket message when the handler throws
- fix: close a socket with 1009 before a large message is in memory
- fix: write bytes as base64url in the logs and the analytics, as in a response
- fix: an idempotent replay reads the stored Data with the contract of its status, so it keeps the types of the first response
- feature: Work.onRollback runs an action if the work of the request does not commit
- fix: share the requests in flight, the concurrency limits and the local rate store between App.only and mapRoutes views of an app
- fix: give a startup issue for a root that the unit of work does not take, instead of a TypeError
- fix: read the outbox, the job store, the operations and the unbound function of an App held as App<Object?, Object?> (outboxOf, jobStoreOf, operationsOf, unboundOf); JobRunner.of and OutboxRelay.of no longer throw
- feature: add warnings to Authenticated; the engine logs them and the request continues
- feature: add extraHeaders and extraQueryParams to Redaction.standard
- feature: add EnqueueJob.refused, for an input of a job that a step before the effect refused
- fix: encode socket messages with the JSON codec, so a timestamp, bytes and a decimal arrive
- fix: keep the connection of a socket when onOpen records an effect
- feature: serve sockets on shelf, the cadence server and relic
- feature: read the messages of a socket and send messages as effects
- feature: run the open of a socket through the decision diagram
- feature: rename each public parse that gives null to tryParse

## 0.14.0

- feature: replace chains through objects with getters
- feature: give each class of core a modifier
- feature: name the magic numbers of the other packages
- feature: wrap the id of a work in a value type
- feature: wrap the hash of a session in a value type
- feature: wrap the id of a request in a value type
- feature: wrap the id of an effect in a value type
- feature: read the sealed kinds of a rate limit
- feature: declare the strict query in the request contract
- feature: wrap the id of a job in a value type
- feature: make the fields of the test kit read only
- feature: make the fields of the trace recorder and the rate-limit headers final

## 0.13.0

- feature: collect the startup issues with pure checks
- feature: put the data last in the arguments of the test kit
- feature: name the optional arguments of the public functions of the core
- feature: put the data last in the public functions of the core
- feature: put the data last in the arguments of the contract package
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in the test kit and the extensions
- feature: name the dependencies of the app deps in core
- feature: give the stores the same names
- fix: index the stores in memory and the dispatch of Lambda
- feature: warn about a text pattern with no maximum length
- fix: build the pointer of a value only when the encoder fails
- fix: find a header of a request without a case fold of each header
- fix: refuse an object with too many keys, and seed the hash of the sets of a client
- fix: split the path one time and match only the routes of its length
- feature: share the suites of the keysets, the filters and the codecs
- feature: share the keyset page of the SQL stores
- feature: give each adapter the same headers of a response
- feature: name the conflict reasons of the stores once
- feature: share the stored Data and the replay of a response
- feature: share the comparison in constant time and the upload id
- feature: share the limits and the scalars of the codecs
- fix: keep the stream flag when a rejection adds effects

## 0.12.0

- fix: give each reason one form, and follow the STE check
- feature: name the values of a URI and the job results the same way
- fix: settle the effects of a request and a job with one settler
- feature: share the codec of a stored issue
- feature: refuse a path with dot segments
- feature: serve the compressed copy of a file
- feature: answer a list of ranges
- feature: shed load when the process is full
- feature: limit the requests in flight
- feature: answer a range for each download
- feature: serve static files from a source
- feature: refuse a cross-site write
- feature: open a circuit after failures
- feature: give the issue of an upstream answer
- feature: authenticate with a session cookie
- feature: record an outbound call
- feature: set cookies with safe defaults
- feature: give the trace context to the handler
- feature: name the test doubles with one rule
- feature: put the dependencies last in each public API
- fix: refuse a path parameter that the template does not have
- feature: wake the relay with LISTEN and NOTIFY
- feature: publish an event through a publisher
- feature: load the configuration from sources

## 0.11.0

- fix: give the version of an OpenAPI document in its servers and parameters
- fix: give the shape of a Lazy rule so its reference resolves
- fix: limit the number of values that a codec decodes
- fix: refuse preconditions on an action handler
- fix: compare the issuer of the caller for an operation
- fix: scope an idempotency key by the issuer and the tenant too
- fix: count an IPv6 client by its /64 network in a limit by address
- fix: refuse a JSON object with the same key two times
- fix: do not meet a required precondition with a bad If-Unmodified-Since
- fix: neutralise the CSV header row and full-width formula characters
- fix: refuse a dev-tool request from a client that is not loopback
- fix: limit the Accept-Language ranges, and choose the language once
- fix: rank HEAD and GET routes together by specificity
- fix: add the CORS headers to a preflight that a route OPTIONS answers
- fix: report a cron schedule with a day that no month has
- fix: refuse a percent escape in a literal segment of a path template
- fix: follow the version rules of W3C Trace Context in SpanContext.parse
- fix: keep a trace with a note that is not a finite number
- fix: drop or pseudonymize a personal key of a map in AnalyticsPolicy
- fix: make a path parameter only of a whole segment in the OpenAPI export
- fix: keep the languages that the quality 0 excludes out of the choice
- fix: accept an origin of each scheme with a host in Cors
- fix: read a whole number as the value of a double flag
- fix: drop the samples with no weight from the decaying reservoir
- fix: count the late rate limits one time for each request
- fix: keep each slot of the grace time with catchUp none
- fix: apply the overlap rule between the missed slots of a catch-up
- fix: cancel a skipped slot only while no worker claimed it
- fix: roll back the work of a streamed body that no client reads
- fix: remove the path version when another source comes first
- fix: refuse a request for a token bucket with a size of 0
- fix: read multipart part headers as UTF-8
- fix: keep the operations store in DevActivity.observe
- fix: write decimals and bytes correctly in CSV streams
- fix: send one Retry-After when the rate-limit store fails
- fix: send the coded ETag in a 304 under compression
- fix: let a Rendered or raw endpoint pass the strict Accept step
- fix: roll back the transaction when bind throws
- fix: do not start a job whose timeout ends after the lease
- fix: send analytics events with timestamps and decimals
- fix: answer a CORS preflight before the version resolution
- fix: refuse an admin path after a path version on the main port
- fix: do not throw for a backoff of more than 72 minutes
- fix: refuse a response header that a server cannot send
- fix: write each index and key as * in the deprecated_used metric
- fix: record an unknown method as _OTHER in the metrics and the spans
- fix: ignore a webhook secret or a debug key of fewer than 16 bytes
- fix: count a limit by API key id only for a verified key
- fix: give the reason phrase, and fix the small papercuts
- feature: give the test app the groups of App.build
- feature: write each issue in one form
- feature: show the codes of the namespace, and test the app that runs
- fix: need Dart 3.11 in each package and starter
- fix: keep preconditions with compression, empty list elements and vendor media types
- fix: cap the issues of a field selection, and neutralise formulas in CSV
- fix: guard the dev tools, and keep the seed of the local issuer out of the runner
- fix: refuse access checks on an endpoint that does not require authentication
- fix: put the API version in the idempotency fingerprint
- fix: keep a cancel of an operation, and write the progress of a job without a wait
- fix: change a job or an outbox entry only with the attempt of its claim
- fix: stop a batch of the job runner at the end of the lease of its claim
- fix: limit the wait for an unread body, and close both sockets of the proxy
- fix: stop a batch of the relay at the end of the lease of its claim
- fix: refuse a response header with CR, LF or NUL
- fix: compare a CORS origin with no wildcard without a suffix
- fix: list the documented issues of each endpoint in the messages
- fix: refuse a step of a cron field that is too large
- fix: give a message for each typed placeholder, and use English when the messages throw
- fix: read the settings groups when the type of the dependencies is inferred
- fix: skip each slot while an older run is open

## 0.10.0

- fix: check the gateway trust of each authenticator, and keep the issuer seed private
- fix: give the admin routes a scope by default
- fix: refuse a timestamp out of range, and limit the depth of a JSON part
- fix: read only the forwarded header that the proxy writes
- feature: give the settings of an app in groups
- feature: add the groups of the settings of an app
- feature: read a header with an index, and export the HTTP dates
- feature: make a route from a function
- feature: use the type of a simple app in the starters
- feature: add the type of a simple app
- feature: remove the call of a field
- fix: give the name of a type in place of the default text
- fix: clear the small DCM rules
- feature: make issues from a list that can be empty
- fix: show no null in the texts of cadence
- feature: document the excluded fields
- feature: remove the excluded fields of a response
- feature: read the excluded fields of a selection

## 0.9.0

- feature: give the last event id and a heartbeat
- feature: stream the items of a response as Server-Sent Events
- feature: replace each handler of an app with documented responses
- fix: write the states of an operation for a job from SQS
- fix: leave the retention of operations to purge
- feature: keep operations in Postgres
- feature: serve the status of an operation
- feature: answer 202 with an operation that a job runs
- feature: refresh the flags of a remote source in the background
- feature: turn an endpoint off with a flag
- feature: read feature flags from a source that the app gives
- feature: document the fields parameter
- feature: keep only the selected fields of a response
- feature: give the groups of fields as dependentRequired
- feature: accept a JSON merge patch on a PATCH endpoint
- feature: close a connection whose client does not read the response
- feature: refuse a request body that stalls with 408
- feature: group the timeouts of a request in a Timeouts value
- fix: refuse a JSON body deeper than 512 levels in the codec
- feature: redact the names that an exact, prefix, suffix or custom matcher finds
- feature: serve a built-in OpenAPI viewer by default
- fix: read an empty file part of a form as absent
- fix: keep the Content-Length of a HEAD response
- fix: log a failed afterCommit effect of a job
- fix: give 400 for a query whose escapes do not decode

## 0.8.0

- feature: name the OpenAPI extensions and the debug header with the namespace
- feature: give the issue codes of the framework a namespace

## 0.7.1

- fix: document the 304 of the OpenAPI document
- fix: join the trace of the caller from traceparent
- fix: give a retired version its migration link
- fix: give the version issues the pointer of their source
- fix: resolve the API version with the clock of the app
- fix: accept the stream forms at accept_matches with strictAccept

## 0.7.0

- feature: add DynamoDB rate-limit store
- feature: list the streaming routes that a buffered integration buffers
- feature: refuse a gateway authenticator on a runtime with no gateway
- feature: run after-response work within the invocation deadline

## 0.6.0

- feature: warn on undeclared issues at runtime
- feature: add cadenceFrog for the file routes of dart_frog
- feature: mount a cadence app under a path in a RelicApp
- feature: move AfterResponseQueue, JobWorkers and RelayWorker into cadence

## 0.5.0

- feature: add explain dry runs
- feature: add explorer routes, contracts, jobs and outbox views
- feature: add dev-only /_cadence routes and the production guard
- feature: keep traces requested by a signed debug header
- feature: add trace sampling rules
- feature: add TraceStore with in-memory and file stores
- feature: add health checks and opt-in admin routes
- feature: record the standard metrics in the registry
- feature: add the metric registry with meters, histograms and timers
- fix: give each effect the time of the clock of the app
- feature: add cadence_lints with no-throw rules
- feature: add the optional OpenAPI viewer page and the production warning
- feature: add opt-in OpenApiRoutes serving the document per version
- feature: share the OpenAPI builder between the CLI and the runtime
- feature: link relay and job spans to the request
- feature: record request and phase spans
- feature: pseudonymise personal fields in analytics
- feature: add analytics effects and sinks
- feature: give 422 to validation issues
- feature: emit the standard metric set
- feature: add a metrics sink and MetricsInterceptor
- feature: add hasLog and MkLogger
- feature: add the logger to EffectContext and JobContext
- feature: add text and logfmt formats, and outputs with their own level
- feature: add Logger with six levels and ctx.logger with request fields
- feature: send 429, Retry-After and RateLimit headers
- feature: add pre-auth and post-auth rate-limit nodes
- feature: add InMemoryRateLimitStore
- feature: add RateLimit policies and keys

## 0.4.0

- feature: add StreamedPayload for NDJSON, CBOR sequences and CSV
- feature: deduplicate on provider event ids
- feature: add WebhookAuthenticator with freshness checks
- feature: render problems as XML
- feature: visit the response nodes of the reply
- feature: answer 503 when no connection is free in time

## 0.3.0

- feature: run the outbox relay as a built-in job
- feature: add scheduled jobs with slot ids
- feature: retry, requeue and dead-letter job attempts
- feature: run each job attempt in its own unit of work
- feature: enqueue jobs through effects
- feature: add Job, JobOutcome and JobRegistry
- feature: add FileUpload rules with content sniffing
- feature: add MultipartCodec
- feature: add AnyOf and freshAuth step-up
- feature: add Oidc and BearerJwtAuthenticator
- feature: add opt-in offset paging
- feature: add @Paged declarations and startup checks
- feature: add OutgoingPage and the Link header
- feature: sign and verify query-bound cursors

## 0.2.0

- feature: add per-endpoint cache policies
- feature: add SecurityPolicy.cors with preflight handling
- feature: send Deprecation, Sunset and Link headers
- feature: choose issue messages from Accept-Language
- feature: add CompressionInterceptor
- feature: add Rendered payloads
- feature: add MethodPolicy.strict for read-only safe methods
- feature: add the QUERY method
- feature: set api-version, Vary and expose headers
- feature: add ResponseSpec.byVersion
- feature: route by Endpoint.versions
- feature: resolve the request version with 400 and 410
- feature: add VersionPolicy and version sources
- feature: add effect matchers, MkApp.relay and event snapshots
- feature: order relay deliveries and dead-letter failures
- feature: add OutboxRelay with leases and runOnce
- feature: dispatch eager effects after the response
- feature: append outbox effects during settle
- feature: add OutboxStore and FakeOutboxStore
- feature: add idempotency startup checks
- feature: complete or release keys during settle
- feature: claim, replay and reject reused keys
- feature: fingerprint parsed requests and scope keys
- feature: add IdempotencyStore and FakeIdempotencyStore
- feature: parse and validate Idempotency-Key
- fix: add loaded validators only to GET and HEAD responses
- feature: evaluate If-None-Match and If-Modified-Since with 304
- feature: evaluate If-Match and If-Unmodified-Since with 412
- feature: add ETag and Last-Modified to resource responses
- feature: add ResourceHandler and Lookup for RETRIEVE

## 0.1.0

- feature: add ClientIp.fromForwarded with trusted hops
- feature: serve the shop locally from bin/server.dart
- feature: add product model, store and transformer
- feature: enforce the request timeout
- feature: hide internal problem detail in production
- feature: enforce request limits from SecurityPolicy
- feature: add secure headers and no-store for authenticated responses
- feature: add SecurityPolicy with strict and relaxed presets
- feature: rerun whole requests on retryable commit failures
- feature: add WorkScope.none with unbound dependencies
- feature: add WorkOptions and per-route work overrides
- feature: add MkAuthenticator, MkClock and MkIds
- feature: group documented issues by status
- feature: return after-response work from App.call
- feature: deliver or discard effects with the commit decision
- feature: add recorded effects and EffectRegistry
- feature: derive implied issues from endpoint declarations
- feature: add UnitOfWork.none and the missing-work warning
- feature: refuse calls on closed or foreign units of work
- feature: add settle step with commitWhen
- feature: begin a unit of work per request and bind D
- feature: add UnitOfWork with root and request dependencies
- feature: adopt X-Request-Id and log one summary line per request
- feature: add interceptor chain with Exchange and withRoot
- feature: strip HEAD bodies and set X-Request-Id
- feature: add the safety net for thrown exceptions
- feature: check outgoing data against the response contract
- feature: negotiate Accept and run handle in the PROCESS phase
- feature: add RequestContext and the ensureAuthorized and ensurePaid gates
- feature: add sealed ApiHandler with ActionHandler
- feature: require declared precondition headers with 428
- feature: parse incoming requests in from_content
- feature: add 413 and 415 body checks
- feature: enforce Endpoint.authentication with 401 and 403
- feature: add Authenticator, Identity and NoAuthenticator
- feature: answer 501, 405, OPTIONS and TRACE in the SYSTEM phase
- feature: add SystemPolicy with 503, 414 and 431 checks
- feature: add RouteListing and App.describe
- feature: add App.build and an App.call that never throws
- feature: collect startup issues for App.build
- feature: add route keys, byName lookup and overlap detection
- feature: add Route.of and RouteTable with 404 and 405
- feature: add path templates with parameter matching
- feature: add ResponseSpec and the general Endpoint constructor
- feature: encode replies into RawResponse
- feature: add CodecRegistry with Accept negotiation
- feature: add canDecode and canEncode flags to codecs
- feature: add decode-only FormCodec
- feature: add Codec interface and JsonCodec
- feature: add Payload and Reply variants
- feature: add MapOf with key and value rules
- feature: redact values once before any log sink
- feature: add request summary line and JSON logs
- feature: add DecisionTrace and the Node enum
- feature: add RawResponse and EncodedBody
- feature: add RawRequest with RequestBody, RequestMeta and Principal
- feature: add Headers, HttpMethod and StatusClass
