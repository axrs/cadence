# Issue kinds

Each issue kind of the cadence packages: its code, its status, its params and whether a client can see it. `tool/gen_reference.dart` writes this page from the code. Do not change it. This page describes cadence 0.1, a pre-release.

An internal kind goes to the logs only. The client gets `cadence.internal` with status 500 in its place. A param with `?` is not in each problem. The source is the part of the request that the issue names when the code does not give one: `Any` means that the code always gives it. An app with a namespace, `App.build(namespace: "shop")`, gives each `cadence.` code with its namespace, for example `shop.not_found`. See [Checked and issues](../concepts/checked-and-issues.md).

## `cadence`

| Code | Status | Kind | Params | Source | What it means |
|---|---|---|---|---|---|
| `cadence.health_check_failed` | 503 | `HealthCheckFailed` | `check`, `message` | internal | A health check that is not healthy. |

## `cadence_contract`

| Code | Status | Kind | Params | Source | What it means |
|---|---|---|---|---|---|
| `cadence.authentication_invalid` | 401 | `AuthenticationInvalid` | None | auth | A request with credentials that are not correct, for example a token that has expired. |
| `cadence.authentication_required` | 401 | `AuthenticationRequired` | `scheme?` | auth | A request without the credentials that the endpoint needs. |
| `cadence.conflict` | 409 | `Conflict` | `reason?` | resource | The request does not agree with the current state of the resource. |
| `cadence.contract_violation` (internal) | 500 | `ContractViolation` | `contract`, `direction` | internal | A value that the app made or read does not obey its `contract`. |
| `cadence.cross_site_request` | 403 | `CrossSiteRequest` | `site?` | auth | A write with a cookie that comes from a page of another site. |
| `cadence.cursor_expired` | 422 | `CursorExpired` | None | query | The cursor is too old. |
| `cadence.cursor_mismatch` | 422 | `CursorMismatch` | `part` | query | The cursor is for a different endpoint, API version or query. |
| `cadence.deadline_exceeded` | 504 | `DeadlineExceeded` | None | upstream | The deadline of the request passed before a call to another system completed. |
| `cadence.duplicate_item` | 422 | `DuplicateItem` | `index`, `by?` | body | An item of a list is the same as an item before it, but the list needs unique items. |
| `cadence.field_not_selectable` | 400 | `FieldNotSelectable` | `path`, `allowed` | query | A path in `?fields=` that the endpoint does not let a client select. |
| `cadence.file_type_mismatch` | 422 | `FileTypeMismatch` | `declared`, `sniffed` | body | The media type that the client declared for a file does not agree with the sniffed type. |
| `cadence.file_type_not_allowed` | 422 | `FileTypeNotAllowed` | `received`, `allowed` | body | The sniffed media type of a file is not one of the `allowed` types. |
| `cadence.forbidden` | 403 | `Forbidden` | `permission?`, `reason?` | auth | The caller does not have the permission for the operation. |
| `cadence.gone` | 410 | `Gone` | `resource`, `id?` | resource | The resource existed, but it does not exist now. |
| `cadence.idempotency_in_progress` | 409 | `IdempotencyInProgress` | None | resource | An earlier request with the same idempotency key did not complete yet. |
| `cadence.idempotency_key_reused` | 422 | `IdempotencyKeyReused` | None | resource | An earlier request used the same idempotency key with a different body. |
| `cadence.identity_unresolvable` | 403 | `IdentityUnresolvable` | None | auth | The credentials are correct, but the app does not know the identity that they name. |
| `cadence.inconsistent` | 422 | `Inconsistent` | `fields`, `rule` | body | Two or more fields do not agree with a `rule` between them. |
| `cadence.insufficient_scope` | 403 | `InsufficientScope` | `required`, `granted` | auth | The credentials do not have all the scopes that the endpoint needs. |
| `cadence.insufficient_user_authentication` | 401 | `InsufficientUserAuthentication` | `maxAge` | auth | The caller authenticated too long ago for the endpoint (RFC 9470, step-up authentication). |
| `cadence.internal` | 500 | `Internal` | None | internal | The public form of all internal issues of a response. |
| `cadence.invalid_cursor` | 422 | `InvalidCursor` | None | query | The cursor is not a cursor of this service: its form is not valid, or its signature does not agree. |
| `cadence.invalid_format` | 422 | `InvalidFormat` | `format`, `name` | body | A text does not have the `format` that the schema needs. |
| `cadence.invalid_image` | 422 | `InvalidImage` | None | body | A file must be an image, but the rule cannot read the width and the height of the image. |
| `cadence.malformed` | 400 | `Malformed` | `format`, `offset?` | body | A body that the codec cannot decode, for example JSON with a syntax error, or a query with an escape that is not UTF-8. |
| `cadence.method_not_allowed` | 405 | `MethodNotAllowed` | `method`, `allowed` | resource | A request with a method that the path does not accept. |
| `cadence.no_sample` (internal) | 500 | `NoSample` | `rule`, `reason` | internal | A sampler cannot make a correct value for the `rule`. |
| `cadence.no_variant_matched` | 422 | `NoVariantMatched` | `discriminator?` | body | No variant of a union accepts the value. |
| `cadence.not_acceptable` | 406 | `NotAcceptable` | `accept`, `available` | header | A request that accepts no media type that the endpoint can give. |
| `cadence.not_found` | 404 | `NotFound` | `resource`, `id?` | resource | The resource does not exist, or the caller cannot know that it exists. |
| `cadence.not_implemented` | 501 | `NotImplemented` | `method` | internal | A request with a method that the server does not know, for example `PROPFIND`. |
| `cadence.not_multiple_of` | 422 | `NotMultipleOf` | `step` | body | A number is not a multiple of `step`. |
| `cadence.not_one_of` | 422 | `NotOneOf` | `allowed` | body | A value is not one of the `allowed` values. |
| `cadence.null_not_allowed` | 422 | `NullNotAllowed` | None | body | A value is `null`, but the schema does not allow `null`. |
| `cadence.payload_too_large` | 413 | `PayloadTooLarge` | `limit` | body | A body that is larger than the `limit`. |
| `cadence.payment_required` | 402 | `PaymentRequired` | `feature?`, `plan?` | auth | The plan of the caller does not include the feature. |
| `cadence.precondition_failed` | 412 | `PreconditionFailed` | `header` | resource | A precondition header does not agree with the current state of the resource. |
| `cadence.precondition_required` | 428 | `PreconditionRequired` | `header` | resource | The endpoint needs a precondition header, but the request does not have it. |
| `cadence.quota_exceeded` | 429 | `QuotaExceeded` | `policy`, `limit`, `resetsAt` | auth | A caller that used all of a quota of its plan. |
| `cadence.rate_limited` | 429 | `RateLimited` | `policy`, `limit`, `window`, `retryAfter` | auth | A caller that is over a rate limit with a short window. |
| `cadence.request_timed_out` | 408 | `RequestTimedOut` | `limitMs` | body | A request body that stopped for longer than the `limit` between two chunks (`408`). |
| `cadence.required` | 422 | `Required` | None | body | A value that must be present is absent. |
| `cadence.response_too_large` | 413 | `ResponseTooLarge` | `limit` | internal | A response that is larger than the `limit` of the runtime, for example a buffered Lambda integration. |
| `cadence.too_deep` | 400 | `TooDeep` | `limit` | body | The value is nested deeper than the limit, for example a recursive contract or the decoded Data of a body. |
| `cadence.too_large` | 422 | `TooLarge` | `measure`, `limit`, `inclusive` | body | A value is larger than the upper `bound`. |
| `cadence.too_many_issues` | 400 | `TooManyIssues` | `limit` | body | The parse found more issues than the limit, and stopped. |
| `cadence.too_small` | 422 | `TooSmall` | `measure`, `limit`, `inclusive` | body | A value is smaller than the lower `bound`. |
| `cadence.type_mismatch` | 422 | `TypeMismatch` | `expected`, `received` | body | A value has the wrong type, for example a text where the schema needs a number. |
| `cadence.unavailable` | 503 | `Unavailable` | `retryAfter?` | internal | The service cannot accept requests now, for example during maintenance or an overload. |
| `cadence.unexpected` (internal) | 500 | `Unexpected` | None | internal | An exception that the code did not expect. |
| `cadence.unknown_field` | 422 | `UnknownField` | `name` | body | An object has a field that its schema does not know. |
| `cadence.unregistered_effect` (internal) | 500 | `UnregisteredEffect` | `type` | internal | The code recorded an effect of a `type` that has no route in the effect registry. |
| `cadence.unsupported_media_type` | 415 | `UnsupportedMediaType` | `received?`, `supported` | header | A body with a media type that the endpoint does not accept. |
| `cadence.unsupported_version` | 400 | `UnsupportedVersion` | `requested`, `supported` | header | The app does not know the `requested` version. |
| `cadence.upgrade_required` | 426 | `UpgradeRequired` | None | header | A request to a socket endpoint that does not ask for the upgrade to a WebSocket (`426`). |
| `cadence.upstream_failed` | 502 | `UpstreamFailed` | `service`, `upstreamStatus?` | upstream | A call to the `service` failed. |
| `cadence.upstream_timeout` | 504 | `UpstreamTimedOut` | `service` | upstream | A call to the `service` did not complete in time. |
| `cadence.upstream_unavailable` | 503 | `UpstreamUnavailable` | `service`, `retryAfter?` | upstream | The `service` cannot accept calls now: it gave `429` or `503`, or a circuit breaker stops the calls to it. |
| `cadence.version_conflict` | 400 | `VersionConflict` | `values` | header | Two sources of the request gave different versions. |
| `cadence.version_required` | 400 | `VersionRequired` | `sources` | header | The request gave no API version, and the app requires one. |
| `cadence.version_retired` | 410 | `VersionRetired` | `version`, `sunset` | header | The `version` is past its `sunset`. |
| `cadence.work_closed` (internal) | 500 | `WorkClosed` | None | internal | The code used a store after its unit of work closed, for example from a call that it did not await. |
| `cadence.work_mismatch` (internal) | 500 | `WorkMismatch` | None | internal | The code used a store of one request from a different request. |

## `cadence_test`

| Code | Status | Kind | Params | Source | What it means |
|---|---|---|---|---|---|
| `cadence_test.store_called_outside_work` | 500 | `StoreCalledOutsideWork` | `store`, `call`, `workId` | resource | The issue of a store call outside the open work of its request. |
| `cadence_test.unused_answers` | 500 | `UnusedAnswers` | `unused` | resource | The issue of `MkQueue.verifyAllUsed`: the mock did not give each of its answers. |
| `cadence_test.work_not_settled` | 500 | `WorkNotSettled` | `workId`, `state` | resource | The issue of a work that did not commit or roll back. |

## `cadence_treble`

| Code | Status | Kind | Params | Source | What it means |
|---|---|---|---|---|---|
| `client.unreadable_problem` | 502 | `UnreadableProblem` | `status`, `contentType?`, `snippet` | upstream | The issue of a response with a status of 400 or more whose body is not a cadence problem. |

## `cadence_uploads`

| Code | Status | Kind | Params | Source | What it means |
|---|---|---|---|---|---|
| `cadence.upload_already_claimed` | 409 | `UploadAlreadyClaimed` | `uploadId` | resource | A request claimed the upload before. |
| `cadence.upload_not_found` | 400 | `UploadNotFound` | `uploadId` | resource | No upload has the id, or the upload belongs to a different subject. |
| `cadence.upload_not_ready` | 409 | `UploadNotReady` | `uploadId`, `state` | resource | The upload is pending or rejected. |
| `cadence.upload_purpose_mismatch` | 400 | `UploadPurposeMismatch` | `expected`, `received` | resource | The upload has a different purpose than the claim. |
