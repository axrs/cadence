# Changelog

## 1.0.0

- fix: limit the time of each message of a socket to the request timeout
- fix: refuse a timestamp whose year in UTC is not from 0000 to 9999
- feature: RequestText.csv gives one text for a list in the path or a header
- fix: RequestText.query gives an UnsendableText for a CSV item with a comma or a space at an end
- fix: record no raw value in the issues of Refined and Many
- feature: run the open of a socket through the decision diagram
- feature: declare a socket endpoint with its message contracts

## 0.14.0

- feature: replace chains through objects with getters
- feature: read the sealed kinds of a rate limit
- feature: declare the strict query in the request contract
- feature: model the kinds of a rate limit with a sealed type
- feature: give the schema descriptions typed constraints

## 0.13.0

- feature: put the data last in Schema.check
- feature: put the data last in the arguments of the contract package
- feature: name the optional arguments of the issue kinds
- fix: look up the choices, the sorts and the fields in a map
- fix: refuse an object with too many keys, and seed the hash of the sets of a client
- fix: stop the parse of the fields after the cap of issues

## 0.12.0

- fix: give each reason one form, and follow the STE check
- feature: limit the requests in flight
- feature: refuse a cross-site write
- feature: give the issue of an upstream answer
- feature: read a configuration with a contract

## 0.11.0

- fix: give the shape of a Lazy rule so its reference resolves
- fix: do not read two null values as duplicates in Many uniqueBy
- fix: accept a leap second in Timestamp
- fix: keep the name of a schema in Nullable, PersonalField and SensitiveField
- fix: give InvalidFormat for a bad location of an OperationStatus
- fix: match the items of two sets one to one in ValueEquality
- fix: read an int first step of withPath as a key of the map
- fix: remove the Arabic letter mark and line separators in cleanFilename
- fix: refuse control characters in an Email
- fix: leave null items out of a query parameter in RequestText
- fix: quote a cookie value, and leave out a value that adds a cookie
- fix: limit a sampled text and bytes to the size
- fix: round up the waits in the params of Unavailable and RateLimited
- fix: accept the Windows type aliases and MP3 frames in FileUpload
- fix: trim the items of a comma list and of the in filter
- fix: read an empty text as an empty object under fromText
- fix: refuse a URI with a character that RFC 3986 does not allow
- fix: do not throw for an ftyp brand that is not ASCII
- fix: parse each object one time in a tryEach union
- fix: do not run the pattern of a text that is too long
- fix: count a limit by API key id only for a verified key
- fix: give the reason phrase, and fix the small papercuts
- feature: read a request that has only a body
- feature: write each issue in one form
- fix: need Dart 3.11 in each package and starter
- fix: cap the issues of a field selection, and neutralise formulas in CSV
- fix: refuse access checks on an endpoint that does not require authentication
- fix: limit the length of the text of a number, and give each Slang argument its form
- fix: give a message for each typed placeholder, and use English when the messages throw

## 0.10.0

- feature: give the key and the arguments of the message of each kind
- feature: remove the call of a field
- feature: read a field with value
- fix: clear the small DCM rules
- feature: make issues from a list that can be empty
- fix: show no null in the texts of the other packages
- feature: read the excluded fields of a selection

## 0.9.0

- feature: stream the items of a response as Server-Sent Events
- feature: replace each handler of an app with documented responses
- feature: wait for an operation in the Dart client
- feature: serve the status of an operation
- feature: answer 202 with an operation that a job runs
- feature: turn an endpoint off with a flag
- feature: read feature flags from a source that the app gives
- feature: declare the fields that a client can select
- feature: generate the readers of PATCH contracts
- feature: accept a JSON merge patch on a PATCH endpoint
- feature: require a group of fields together
- feature: tell a missing key from a null in a Patch value
- feature: check the samples of each contract
- feature: give correct samples of a schema from its rules
- feature: refuse a request body that stalls with 408
- feature: group the timeouts of a request in a Timeouts value
- fix: give 400 for a query whose escapes do not decode

## 0.8.0

- feature: give the issue codes of the framework a namespace

## 0.7.1

- fix: ignore the unknown fields of a response in the client

## 0.7.0

- feature: answer 413 for streams on buffered integrations

## 0.6.0

- feature: record issue coverage in strict MkApp, with untested

## 0.5.0

- feature: generate toRequest and describe
- feature: generate equality and copyWith
- feature: add rules_must_be_const
- feature: add contract annotations for code generation
- feature: pseudonymise personal fields in analytics
- feature: give 422 to validation issues
- feature: add pre-auth and post-auth rate-limit nodes
- feature: add RateLimit policies and keys

## 0.4.0

- feature: add StreamedPayload for NDJSON, CBOR sequences and CSV
- feature: deduplicate on provider event ids
- feature: add XmlCodec

## 0.3.0

- feature: add FileUpload rules with content sniffing
- feature: add AnyOf and freshAuth step-up
- feature: add opt-in offset paging
- feature: add OutgoingPage and the Link header
- feature: sign and verify query-bound cursors
- feature: parse PageRequest limit, sort and filters

## 0.2.0

- feature: add per-endpoint cache policies
- feature: add the QUERY method
- feature: add RequestContract.upgrade
- feature: add ResponseSpec.byVersion
- feature: route by Endpoint.versions
- feature: add VersionPolicy and version sources
- feature: add idempotency startup checks
- feature: parse and validate Idempotency-Key

## 0.1.0

- feature: add contract snapshots
- feature: serve the shop locally from bin/server.dart
- feature: enforce the request timeout
- feature: hide internal problem detail in production
- feature: add field deprecation metadata
- feature: add MkRequest builders
- feature: check outgoing data against the response contract
- feature: answer 501, 405, OPTIONS and TRACE in the SYSTEM phase
- feature: add issues declarations with IssueInfo
- feature: add idempotency, body limit and consumes declarations
- feature: add authentication, access and precondition declarations
- feature: add Endpoint method constructors
- feature: add ResponseSpec and the general Endpoint constructor
- feature: add Present, CookieParam and IssueCode annotations
- feature: add body reading with BodyRule
- feature: add RequestContract for path, query and headers
- feature: add Choice rule for enums
- feature: add coercion rules per request source
- feature: add row contracts and a stable describe tree
- feature: add Contract with toData and round-trip parse
- feature: add unknown-key strictness and absent versus null
- feature: add Schema.object with typed collecting reads
- feature: add recursive schemas with depth and size limits
- feature: add discriminated unions
- feature: add Nullable, Mapped and Refined
- feature: add MapOf with key and value rules
- feature: add Many with size, uniqueness and csv rules
- feature: apply visibility, truncation and redaction to problems
- feature: add Flag, Timestamp, DateOnly, Bytes, Uuid and Email
- feature: add EnglishIssueMessages
- feature: add TextRule, Integer, Number and DecimalRule
- feature: render issues as RFC 9457 problem data
- feature: add Schema with collecting parse and describe
- feature: add timestamp, bytes, decimal and DataFile to Data
- feature: add Data equality, debug form and withPath
- feature: resolve response status from issues
- feature: add non-empty Issues collection
- feature: add the other internal issue kinds
- feature: add HTTP and system issue kinds
- feature: add input validation issue kinds
- feature: add Issue with visibility, received, hints and params
- feature: add IssueSource and JSON Pointer paths
- feature: Future<Checked> extensions and combinators
- feature: mapIssues and guard a checked class
- feature: Checked with Pass, Fail and helper functions
