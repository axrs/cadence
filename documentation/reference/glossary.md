# Glossary

The words that the documentation uses with one meaning. Each term links to the page that explains it. This page
describes cadence 0.1, a pre-release.

| Term | Meaning | See |
|---|---|---|
| Adapter | The code that changes the request and the response of a runtime into `RawRequest` and `RawResponse`, and back | [The transport-neutral core](../concepts/architecture.md#the-transport-neutral-core) |
| `App.build` | The one entry point at startup. It takes the routes, the root and the options, does no I/O, and gives `Checked<App>` with every issue of the configuration | [The app](../concepts/architecture.md#the-app) |
| `Checked<T>` | `Pass<T>` with a value, or `Fail<T>` with the issues. Public APIs give it, and do not throw | [Checked and issues](../concepts/checked-and-issues.md) |
| Codec | Changes Data into the bytes of one media type, for example JSON or CBOR, and back | [Codecs](../concepts/negotiation.md#codecs) |
| Contract | A named shape in two directions: a rule that reads Data into a `T`, and `toData` that writes a `T` as Data | [Contracts](../concepts/contracts.md) |
| Data | The neutral form of a value between a codec and a rule: `null`, `bool`, numbers, text, bytes, a time, a list or a map with text keys | [Contracts](../concepts/contracts.md#the-idea) |
| `DecisionTrace` | The record of one request: each node, note, settle step, effect and outbound call. The logs, the spans, the metrics and the explorer come from it | [A trace](../concepts/request-flow.md#a-trace) |
| Decision node | One step of the request flow, for example `is_authorized`. Its wire name is in the traces, the logs and the metrics | [Decision nodes](nodes.md) |
| Effect | A side effect that a handler records with `ctx.effects.record`, and does not do. The outbox, the eager delivery or the work after the commit delivers it | [Effects](../concepts/units-of-work.md#effects) |
| Endpoint | The public description of a route: the method, the path, the incoming contract, the responses and the issues. A client can use it | [Endpoints](../concepts/handlers.md#endpoints) |
| Handler | The code of the server for one endpoint | [Handlers](../concepts/handlers.md#handlers) |
| Identity | The result of authentication: the subject, the issuer, the kind of credential, the scopes, the tenant, the claims and the user | [The identity](../guides/authentication.md#the-identity) |
| Issue | One problem, with a kind, a path and a source. A `Fail` has one or more | [Checked and issues](../concepts/checked-and-issues.md#the-idea) |
| Issue kind | What is wrong, with typed params, a stable code and a status, for example `NotFound` | [Issue kinds](issues.md) |
| Job | A unit of work in the background, with an incoming contract. An `EnqueueJob` effect or a schedule starts it | [Jobs](../guides/jobs.md) |
| Problem | The response of an error: RFC 9457 problem details, with the issues of the response | [The problem document](../concepts/checked-and-issues.md#the-problem-document) |
| Reply | What a handler gives: a response with a status and a payload, or a `Reject` with issues | [Replies](../concepts/handlers.md#replies) |
| Request dependencies (`D`) | The things of one request, bound to its unit of work: the stores on the open transaction, the outbox and the idempotency store | [Dependencies](../concepts/architecture.md#dependencies-r-and-d) |
| Root dependencies (`R`) | The things of the process: pools, clients and settings. The app makes them one time | [Dependencies](../concepts/architecture.md#dependencies-r-and-d) |
| Rule | A `Schema<T>`: it reads Data, and gives a `T` or the issues | [Rules](../concepts/contracts.md#rules) |
| Settle step | The step of the engine that commits or rolls back the unit of work, with the commit policy. The default commits a status below 400 | [The settle step](../concepts/units-of-work.md#the-settle-step) |
| Unit of work | The transaction of one request (`UnitOfWork<R, D>`). The engine begins it before the handler, and settles it one time | [Units of work](../concepts/units-of-work.md) |
