# Concepts

One idea for each page.

For: A user who wants to understand. This section describes cadence 0.1, a pre-release. Back to the [documentation home](../README.md).

## Pages

| Page | What it has |
|---|---|
| [The architecture](architecture.md) | The packages and their rules, the transport-neutral core, `App.build`, and the dependencies `R` and `D` |
| [The request flow](request-flow.md) | The phases and nodes of the decision diagram, the trace, interceptors, the settle step and the safety net |
| [Checked, issues and problems](checked-and-issues.md) | `Checked`, every issue at once, kinds and domain issues, pointers, the status, the problem document and visibility |
| [Contracts, rules and schemas](contracts.md) | Rules and Data, objects, request contracts, coercion by source, nested objects and unions, the outgoing check, descriptions and snapshots |
| [Endpoints, routes and handlers](handlers.md) | `Endpoint`, `ActionHandler` and `ResourceHandler`, `RequestContext`, `Reply`, and route factories |
| [Units of work, transactions and effects](units-of-work.md) | One transaction for each request, the options of the work, retries, effects and their delivery, the settle step and the work after the response |
| [Codecs and content negotiation](negotiation.md) | Payloads, the codecs, `Accept` and 406, `Rendered`, languages and compression |
| [API versions and deprecation](versions.md) | The version policy, endpoints and contracts in a version, the deprecation headers, sunsets, deprecated fields and frozen snapshots |
| [Inspirations and related frameworks](inspirations.md) | Dropwizard, Pedestal and Ring, and the frameworks with a similar flow: Webmachine, Tapir, Servant, Smithy, http4k and others |
