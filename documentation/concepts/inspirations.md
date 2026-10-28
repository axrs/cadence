# Inspirations and related frameworks

The frameworks that cadence takes ideas from, and other frameworks that solve the same problems in a similar way.
Read it to map what you know from another language onto cadence. This page describes cadence 0.1, a pre-release.

## The idea

cadence takes most of its ideas from three frameworks:

| Framework | Language | What cadence takes from it |
|---|---|---|
| [Dropwizard](https://www.dropwizard.io) | Java | The operations of a small service: a registry of named metrics in the process (counters, gauges, histograms, meters and timers) with Dropwizard's JSON shape, health checks, and the admin routes. See [Metrics and health](../operations/metrics-and-health.md). |
| [Pedestal](https://github.com/pedestal/pedestal) | Clojure | Interceptors: named pieces of code in a chain, around the handler of each route, that can answer alone or change the response. See [Interceptors](request-flow.md#interceptors). |
| [Ring](https://github.com/ring-clojure/ring) | Clojure | A handler is a function from a request to a response, and an adapter connects it to a server. An interceptor wraps the rest of the request as Ring middleware does: `intercept(exchange, next)`. See [The architecture](architecture.md). |

## How it fits

Other frameworks have a similar flow: endpoints defined as values, a request flow that follows HTTP, or one app on
many runtimes. The table shows the idea of cadence that each one is closest to.

| Idea of cadence | Similar frameworks | What is the same |
|---|---|---|
| The request flow follows the HTTP decision diagram ([The request flow](request-flow.md)) | [Webmachine](https://github.com/webmachine/webmachine) (Erlang), [Liberator](https://clojure-liberator.github.io/liberator/) (Clojure), [Airship](https://hackage.haskell.org/package/airship) (Haskell) | Webmachine made the HTTP decision diagram. A resource answers questions such as "does it exist?", "is the method allowed?" and "which media type?", and the library walks the diagram to the status. Liberator and Airship port it. |
| An endpoint is a value: one contract gives the server, the client and the documents ([Contracts](contracts.md)) | [Tapir](https://tapir.softwaremill.com) (Scala), [Servant](https://www.servant.dev) (Haskell), [Smithy](https://smithy.io) (AWS), [ts-rest](https://ts-rest.com) and [Effect HttpApi](https://effect.website) (TypeScript) | The path, the inputs, the outputs and the errors of an endpoint are one value. The same value becomes a route on the server, a typed client and an OpenAPI document. Smithy does it with a model language and generated code. |
| Routes as data, with interceptors on each route | [Reitit](https://github.com/metosin/reitit) with Sieppari (Clojure) | The routes are data, and each route has its own chain of interceptors. |
| One app on many runtimes, through adapters ([Runtimes](../runtimes/README.md)) | [http4k](https://www.http4k.org) (Kotlin), [WSGI](https://peps.python.org/pep-3333/) and [ASGI](https://asgi.readthedocs.io) (Python) | An app is a function. http4k runs the same app on many servers and on AWS Lambda; WSGI and ASGI let one Python app run on many servers. |
| A schema checks the input and gives every issue at once ([Checked, issues and problems](checked-and-issues.md)) | [FastAPI](https://fastapi.tiangolo.com) with Pydantic (Python), [Spring](https://spring.io) and [Micronaut](https://micronaut.io) with Bean Validation (Java) | The models of the request check the input and also give the OpenAPI document. |

cadence differs from each of them in some places: public APIs return `Checked` and do not throw, the contracts
are in their own package that a Dart or Flutter client also uses, and handlers record effects and do not call
other systems.

## Where to use it

- Coming from Dropwizard: read [Metrics and health](../operations/metrics-and-health.md).
- Coming from Ring, Pedestal or Reitit: read [The request flow](request-flow.md) and [Endpoints, routes and handlers](handlers.md).
- Coming from Tapir, Servant or Smithy: read [Contracts, rules and schemas](contracts.md) and the
  [Clients](../clients/README.md) section.

