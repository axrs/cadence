# Changelog

## Unreleased

- fix: use port 8080 for a PORT that is not a number in cadence trace
- fix: refuse a kind code that ends with a plural form in messages init
- fix: give InvalidFormat for a bad location of an OperationStatus
- fix: match the items of two sets one to one in ValueEquality
- fix: read an int first step of withPath as a key of the map
- fix: compute the decimal bounds of arbitrary with no rounding error
- fix: read server events in MkServerEvent.parse as a browser does
- fix: try the next answers when a MkQueue condition throws
- fix: keep a row with a NULL item for the array ne filter on Postgres
- fix: complete each close call of a SQLite connection
- fix: refuse a percent escape in a literal segment of a path template
- fix: remove the Arabic letter mark and line separators in cleanFilename
- fix: refuse control characters in an Email
- fix: leave null items out of a query parameter in RequestText
- fix: follow the version rules of W3C Trace Context in SpanContext.parse
- fix: keep a trace with a note that is not a finite number
- fix: give a Fail when the host of startRelic does not resolve
- fix: keep a charset that dart:convert does not know on a relic response
- fix: drop or pseudonymize a personal key of a map in AnalyticsPolicy
- fix: make a path parameter only of a whole segment in the OpenAPI export
- fix: keep the languages that the quality 0 excludes out of the choice
- fix: accept an origin of each scheme with a host in Cors
- fix: write a typed empty set for a Set default in the conversion
- fix: quote a cookie value, and leave out a value that adds a cookie
- fix: reach the sensitive fields of maps and unions in expectRedacted
- fix: limit a sampled text and bytes to the size
- fix: round up the waits in the params of Unavailable and RateLimited
- fix: read a whole number as the value of a double flag
- fix: drop the samples with no weight from the decaying reservoir
- fix: keep each response body with no name in the CDDL document
- fix: count the late rate limits one time for each request
- fix: keep each slot of the grace time with catchUp none
- fix: apply the overlap rule between the missed slots of a catch-up
- fix: bind cadence dev and cadence mock to 127.0.0.1
- fix: wait one second for each receive of cadence job retry and discard
- fix: keep the supervisor up when a worker writes bytes that are not UTF-8
- fix: cancel a skipped slot only while no worker claimed it
- fix: roll back the work of a streamed body that no client reads
- fix: find dot-shorthand constructors in two lints
- fix: require rate-limit headers only on a counted request
- fix: use the clock of the app in MkApp.relay
- fix: mark a new outgoing union variant as breaking in ContractDiff
- fix: serve each version of a route key in the Lambda dispatch
- fix: remove the path version when another source comes first
- fix: refuse a request for a token bucket with a size of 0
- fix: accept the Windows type aliases and MP3 frames in FileUpload
- fix: read multipart part headers as UTF-8
- fix: trim the items of a comma list and of the in filter
- fix: write valid CDDL for an open size and a default
- fix: read the git snapshots of cadence diff as UTF-8
- fix: check the snapshots in the namespace of the app in conventions
- fix: compare the codes in the namespace of the app in the checks
- fix: keep the operations store in DevActivity.observe
- fix: write decimals and bytes correctly in CSV streams
- fix: send one Retry-After when the rate-limit store fails
- fix: cast the array of an in filter to the element type
- fix: give each expectIdempotent check its own keys
- fix: read an empty text as an empty object under fromText
- fix: send the coded ETag in a 304 under compression
- fix: let a Rendered or raw endpoint pass the strict Accept step
- fix: roll back the transaction when bind throws
- fix: accept an absolute path in cadence messages
- fix: refuse a URI with a character that RFC 3986 does not allow
- fix: reload cadence dev when the contracts package changes
- fix: continue the Lambda loop when a streamed body fails
- fix: do not start a job whose timeout ends after the lease
- fix: wait for the open requests when dart_frog stops
- fix: send analytics events with timestamps and decimals
- fix: do not throw for an ftyp brand that is not ASCII
- fix: answer a CORS preflight before the version resolution
- fix: refuse an admin path after a path version on the main port
- fix: do not throw for a backoff of more than 72 minutes
- fix: refuse a response header that a server cannot send
- fix: write each index and key as * in the deprecated_used metric
- fix: parse each object one time in a tryEach union
- fix: take the port of an ALB host, and do not throw on a bad host
- fix: record an unknown method as _OTHER in the metrics and the spans
- fix: do not run the pattern of a text that is too long
- fix: refuse a forwarded header that changes the routed path
- fix: ignore a webhook secret or a debug key of fewer than 16 bytes
- fix: count a limit by API key id only for a verified key
- fix: write a starter CI that finds the packages of cadence
- feature: show the exception in the failure of strict mode
- fix: give the reason phrase, and fix the small papercuts
- feature: give the help of one command and the version
- fix: print the lines of cadence add that compile
- feature: give the test app the groups of App.build
- feature: write each issue in one form
- fix: serve an async app function in cadence dev
- feature: show the codes of the namespace, and test the app that runs
- feature: check the snapshots of the app that runs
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
- fix: refuse base64 with bits after the end, and a time out of range, in the authenticators
- fix: stop a batch of the relay at the end of the lease of its claim
- fix: refuse a response header with CR, LF or NUL
- fix: limit the length of the text of a number, and give each Slang argument its form
- fix: compare a CORS origin with no wildcard without a suffix
- fix: list the documented issues of each endpoint in the messages
- fix: refuse a step of a cron field that is too large
- fix: give a message for each typed placeholder, and use English when the messages throw
- fix: read the settings groups when the type of the dependencies is inferred
- fix: skip each slot while an older run is open

## 0.8.0

- fix: check the gateway trust of each authenticator, and keep the issuer seed private
- fix: give the admin routes a scope by default
- fix: refuse a timestamp out of range, and limit the depth of a JSON part
- fix: read only the forwarded header that the proxy writes
- feature: list the messages that fall back
- feature: write the messages of cadence to a translation file
- feature: give the key and the arguments of the message of each kind
- feature: give the settings of an app in groups
- feature: add the groups of the settings of an app
- feature: show all the headers of a response, and expect a pass
- feature: give the port of a server
- feature: read a header with an index, and export the HTTP dates
- feature: give the name of the project as the namespace of the starter
- feature: read the namespace that the build of the app records
- feature: examine the functions that answer a request
- feature: make a route from a function
- feature: turn on the lints in the starter
- fix: load the plugin in the analysis server of Dart 3.14
- feature: use the type of a simple app in the starters
- feature: add the type of a simple app
- feature: remove the call of a field
- feature: read a field with value
- fix: start dart with no shell on Windows
- fix: give the name of a type in place of the default text
- fix: clear the small DCM rules
- feature: make issues from a list that can be empty
- fix: show no answer in the report of a queue
- fix: show no null in the texts of the command and the generator
- fix: show no null in the texts of the test packages
- fix: show no null in the texts of the other packages
- fix: show no null in the texts of cadence
- feature: document the excluded fields
- feature: remove the excluded fields of a response
- feature: read the excluded fields of a selection
- feature: keep the products of the shop in SQLite
- feature: create a starter on SQLite

## 0.7.0

- fix: take the path of the catch-all route of dart_frog
- feature: give the last event id and a heartbeat
- feature: stream the items of a response as Server-Sent Events
- feature: serve a mock of the app with cadence mock
- feature: choose the response of a mock with Prefer
- feature: replace each handler of an app with documented responses
- fix: write the states of an operation for a job from SQS
- fix: leave the retention of operations to purge
- feature: wait for an operation in the Dart client
- feature: keep operations in Postgres
- feature: serve the status of an operation
- feature: answer 202 with an operation that a job runs
- feature: refresh the flags of a remote source in the background
- feature: turn an endpoint off with a flag
- feature: read feature flags from a source that the app gives
- feature: document the fields parameter
- feature: keep only the selected fields of a response
- feature: give the groups of fields as dependentRequired
- feature: declare the fields that a client can select
- feature: give samples of PATCH contracts
- feature: generate the readers of PATCH contracts
- feature: accept a JSON merge patch on a PATCH endpoint
- feature: require a group of fields together
- feature: tell a missing key from a null in a Patch value
- feature: check the samples of each contract
- feature: give sample requests and responses to the tests of handlers
- feature: check that the rules of a contract agree with its samples
- feature: give correct samples of a schema from its rules
- feature: remove the containers of cadence dev and the schema lists of the stores
- feature: keep the tables of the starters in migrations for Flyway
- feature: ship the tables of the stores as SQL files
- feature: set the idle time of a kept-alive connection
- feature: close a connection whose client does not read the response
- feature: refuse a request body that stalls with 408
- feature: group the timeouts of a request in a Timeouts value
- fix: refuse a JSON body deeper than 512 levels in the codec
- feature: redact the names that an exact, prefix, suffix or custom matcher finds
- feature: serve a built-in OpenAPI viewer by default

## 0.6.0

- fix: give the response when the engine stops to read the body on relic
- feature: add the relic project template
- feature: serve the explorer of cadence dev at the path of the namespace
- feature: read the namespace from cadence.yaml, and check it against the app
- feature: name the OpenAPI extensions and the debug header with the namespace
- feature: add the server project template

## 0.5.0

- fix: run the jobs that a job enqueues in runUntilSettled
- fix: ignore the unknown fields of a response in the client
- fix: document the 304 of the OpenAPI document
- fix: join the trace of the caller from traceparent
- fix: name the status of the template test for a bad note id
- fix: give a retired version its migration link
- fix: give the version issues the pointer of their source
- fix: resolve the API version with the clock of the app
- fix: give the response when the engine stops to read the body on dart_frog
- fix: give the response when the handler stops to read the body
- fix: accept the stream forms at accept_matches with strictAccept
- feature: add cadence create --cadence-path

## 0.4.0

- feature: write the SQL of the sort indexes to a file
- feature: add cadence outbox for deployed environments
- feature: add cadence job enqueue for deployed environments
- feature: add the dead job commands
- feature: add trace and explorer for deployed environments
- feature: add cadence dev --with aws
- feature: add the Lambda project template
- feature: add CDK and Terraform infra templates
- feature: add cadence infra export as JSON
- feature: add cadence invoke
- feature: add FakeRuntimeApi

## 0.3.0

- feature: generate Mk and Fake implementations
- feature: generate call types from an interface
- feature: warn on undeclared issues at runtime
- feature: add cadence check --issues
- feature: add the dart_frog project template
- fix: declare the issues that --suggest-issues finds in the shop
- feature: add --db postgres to the shelf template
- feature: add cadence upgrade with a codemod runner
- feature: add cadence check --suggest-issues
- feature: add routes --uses and --indexes, and cadence jobs
- feature: add cadence add job and add webhook
- feature: add cadence create
- feature: add the shelf project template
- feature: pass a text log policy from cadence dev to the app

## 0.2.0

- feature: add cadence explain and cadence trace for local traces
- feature: add explorer routes, contracts, jobs and outbox views
- feature: add explorer request list and trace views
- feature: run lints in cadence check
- feature: share the OpenAPI builder between the CLI and the runtime
- feature: add AsyncAPI export
- feature: give 422 to validation issues

## 0.1.0

- feature: add a paged product list
- feature: add cadence webhook send
- feature: give security, servers and the problems of the engine in OpenAPI
- feature: add cadence diff
- feature: add cadence openapi and cadence contracts
- feature: export CDDL
- feature: export OpenAPI 3.1 per version
- feature: export JSON Schema from schemas
- feature: start Postgres for cadence dev --with postgres
- feature: add cadence dev --auth local and cadence token
- feature: add cadence dev --clock-speed
- feature: keep serving and show issues when a rebuild fails
- feature: reload cadence dev on file changes
- feature: add cadence dev serving the dev root
- feature: add cadence routes with --json and --anonymous
- feature: add cadence check
- feature: add cadence_cli with cadence.yaml loading
