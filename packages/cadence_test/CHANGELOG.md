# Changelog

## 1.0.0

- fix: wait for onClose of each socket when a server stops
- fix: FakeJobStore skips a job with the dedupe key of a claimed job, and the job store conformance checks the rule
- fix: FakeOutboxStore removes the records of a work that does not commit
- fix: FakeIdempotencyStore keeps the Data of a response as JSON text, as the real stores do
- feature: the server conformance suite checks that a response has no default headers of dart:io
- fix: MkApp.of reads the operations and the unbound function of the app without a type check
- fix: keep the redaction of the app in MkApp.of, and send the standard names with expectRedacted
- feature: send a canary in each extra name of the redaction with expectRedacted
- fix: find a duplicate secret with expectRedacted, and name the outer rule
- fix: carry the sockets of an app through MkApp.of, and take sockets in MkApp
- feature: test a socket handler with MkSocket
- feature: run the open of a socket through the decision diagram
- feature: rename each public parse that gives null to tryParse

## 0.14.0

- feature: move the test kit of AWS Lambda to cadence_lambda_test
- feature: share the adapter of a compiled bootstrap in cadence_test
- feature: move the key of LocalIssuer to LocalIssuerKey
- feature: replace chains through objects with getters
- feature: give each class of core a modifier
- feature: name the magic numbers of the other packages
- feature: wrap the id of a work in a value type
- feature: wrap the id of an upload in a value type
- feature: wrap the id of a request in a value type
- feature: wrap the id of an effect in a value type
- feature: read the sealed kinds of a rate limit
- feature: wrap the ids of webhooks and SQS messages in value types
- feature: wrap the id of a job in a value type
- feature: make the fields of the test kit read only

## 0.13.0

- feature: put the data last in the arguments of sql, sqlite, auth, webhooks, uploads and treble
- feature: put the data last in the arguments of aws and lambda
- feature: put the data last in the arguments of the test kit
- feature: name the optional arguments of the public functions of the core
- feature: put the data last in Schema.check
- feature: name the optional arguments of the issue kinds
- feature: name the dependencies of the app deps in the test kit and the extensions
- feature: name the dependencies of the app deps in core
- feature: give the stores the same names
- feature: warn about a text pattern with no maximum length
- feature: share the suite of the upload stores
- fix: refuse an object with too many keys, and seed the hash of the sets of a client
- feature: run the stop and the workers of each server in one suite
- feature: run the timeouts of each server in one suite
- feature: share the suites of the keysets, the filters and the codecs
- feature: name the conflict reasons of the stores once
- feature: share the stored Data and the replay of a response
- feature: move the test helpers out of the runtime of the extensions
- feature: share the limits and the scalars of the codecs

## 0.12.0

- fix: give each reason one form, and follow the STE check
- fix: settle the effects of a request and a job with one settler
- feature: export only the public API of the CLI and Lambda packages
- feature: show the effect type and the app codes in the test messages
- fix: keep the settings of the app in MkApp.of
- feature: check the dot segments in expectSecureDefaults and the showcase
- feature: refuse a path with dot segments
- feature: serve the compressed copy of a file
- feature: answer a list of ranges
- feature: shed load when the process is full
- feature: limit the requests in flight
- feature: answer a range for each download
- feature: serve the files of a folder
- feature: refuse a cross-site write
- feature: authenticate with a session cookie
- feature: name the test doubles with one rule
- fix: refuse a path parameter that the template does not have
- feature: publish an event through a publisher

## 0.11.0

- fix: give the shape of a Lazy rule so its reference resolves
- fix: meet the preconditions of an endpoint in the mock app
- fix: let expectPagination check the order of the items of each sort
- fix: compute the decimal bounds of arbitrary with no rounding error
- fix: read server events in MkServerEvent.parse as a browser does
- fix: try the next answers when a MkQueue condition throws
- fix: reach the sensitive fields of maps and unions in expectRedacted
- fix: cancel a skipped slot only while no worker claimed it
- fix: require rate-limit headers only on a counted request
- fix: use the clock of the app in MkApp.relay
- fix: mark a new outgoing union variant as breaking in ContractDiff
- fix: read multipart part headers as UTF-8
- fix: check the snapshots in the namespace of the app in conventions
- fix: compare the codes in the namespace of the app in the checks
- fix: give each expectIdempotent check its own keys
- fix: refuse a forwarded header that changes the routed path
- feature: show the exception in the failure of strict mode
- feature: give the test app the groups of App.build
- feature: write each issue in one form
- feature: show the codes of the namespace, and test the app that runs
- feature: check the snapshots of the app that runs
- fix: need Dart 3.11 in each package and starter
- fix: keep a cancel of an operation, and write the progress of a job without a wait
- fix: change a job or an outbox entry only with the attempt of its claim
- fix: skip each slot while an older run is open

## 0.10.0

- fix: read only the forwarded header that the proxy writes
- feature: give the settings of an app in groups
- feature: show all the headers of a response, and expect a pass
- feature: remove the call of a field
- fix: give the name of a type in place of the default text
- fix: clear the small DCM rules
- feature: make issues from a list that can be empty
- fix: show no answer in the report of a queue
- fix: show no null in the texts of the test packages

## 0.9.0

- feature: stream the items of a response as Server-Sent Events
- feature: choose the response of a mock with Prefer
- feature: replace each handler of an app with documented responses
- feature: keep operations in Postgres
- feature: serve the status of an operation
- feature: answer 202 with an operation that a job runs
- feature: read feature flags from a source that the app gives
- feature: document the fields parameter
- feature: give samples of PATCH contracts
- feature: accept a JSON merge patch on a PATCH endpoint
- feature: check the samples of each contract
- feature: give sample requests and responses to the tests of handlers
- feature: check that the rules of a contract agree with its samples
- feature: redact the names that an exact, prefix, suffix or custom matcher finds
- fix: keep the Content-Length of a HEAD response

## 0.8.0

- feature: name the OpenAPI extensions and the debug header with the namespace
- feature: give the issue codes of the framework a namespace

## 0.7.1

- fix: run the jobs that a job enqueues in runUntilSettled
- fix: import only the used names of test_api in the conformance suites

## 0.7.0

- feature: stream responses on streaming integrations
- feature: add MkRuntimeApiServer
- feature: add serveScheduled as a relay shortcut
- feature: handle EventBridge Scheduler events
- feature: add serveJobs for SQS batches
- feature: take client IP and HTTPS from requestContext
- feature: run after-response work within the invocation deadline
- feature: add MkEvents and Lambda conformance adapters
- feature: add FakeRuntimeApi

## 0.6.0

- feature: generate Mk and Fake implementations
- feature: generate call types from an interface
- feature: record issue coverage in strict MkApp, with untested

## 0.5.0

- feature: add MkMetrics and metric matchers
- fix: give each effect the time of the clock of the app
- feature: add the optional OpenAPI viewer page and the production warning
- feature: share the OpenAPI builder between the CLI and the runtime
- feature: link relay and job spans to the request
- feature: give 422 to validation issues
- feature: add MkTelemetry and expectBoundedCardinality
- feature: add hasLog and MkLogger
- feature: add expectConventions
- feature: add expectRedacted
- feature: add MkRateLimits and expectRateLimitHeaders
- feature: add RateLimit policies and keys

## 0.4.0

- feature: add hasStreamProblem and streaming conformance cases
- feature: add StreamedPayload for NDJSON, CBOR sequences and CSV
- feature: deduplicate on provider event ids
- feature: add a job store conformance suite

## 0.3.0

- feature: add MkJobs and job matchers
- feature: add MkRequest.multipart and MkFile
- feature: add MultipartCodec
- feature: add expectPagination with an in-memory keyset

## 0.2.0

- feature: add tagged invalid inputs
- feature: add arbitrary generators for composite rules
- feature: add arbitrary generators for scalar rules
- feature: add expectSecureDefaults
- feature: add SecurityPolicy.cors with preflight handling
- feature: add per-version snapshots, forEachVersion and MkRequest.version
- feature: set api-version, Vary and expose headers
- feature: add effect matchers, MkApp.relay and event snapshots
- feature: order relay deliveries and dead-letter failures
- feature: append outbox effects during settle
- feature: add OutboxStore and FakeOutboxStore
- feature: add idempotency store conformance and expectIdempotent
- feature: add idempotency startup checks
- feature: complete or release keys during settle
- feature: add IdempotencyStore and FakeIdempotencyStore
- feature: add ResourceHandler and Lookup for RETRIEVE

## 0.1.0

- feature: classify snapshot changes with ContractDiff
- feature: add contract snapshots
- feature: add expectRoundTrip and forEachCodec
- feature: serve the shop locally from bin/server.dart
- feature: add AfterResponseMode to MkApp
- feature: enforce the request timeout
- feature: enforce request limits from SecurityPolicy
- feature: add secure headers and no-store for authenticated responses
- feature: add SecurityPolicy with strict and relaxed presets
- feature: rerun whole requests on retryable commit failures
- feature: add WorkOptions and per-route work overrides
- feature: add HandlerProbe and sendConcurrently
- feature: add MkAuthenticator, MkClock and MkIds
- feature: add strict mode to MkApp
- feature: return after-response work from App.call
- feature: add InMemoryAdapter
- feature: add runAdapterConformance
- feature: add UnitOfWork.none and the missing-work warning
- feature: add FakeUnitOfWork with strict scope checks
- feature: refuse calls on closed or foreign units of work
- feature: add MkApp over App.build
- feature: add visited, haltedAt and hasNote trace matchers
- feature: add issue, problem and Checked matchers
- feature: add status, data, contract and header matchers
- feature: add MkResponse with decoded data and issues
- feature: add MkRequest builders
- feature: add MkReply variants and allAnswersUsed
- feature: add take, takeAll, unused and describe to MkQueue
- feature: add MkQueue with next, reply and conditions
