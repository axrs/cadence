# cadence documentation

cadence is a framework for HTTP services in Dart. You write a handler one time, and it runs unchanged on a local
server (shelf), on AWS Lambda, on dart_frog and on relic. Each request follows the HTTP decision diagram, so the
status of each response comes from one set of rules. Public APIs give a `Checked` value (`Pass` or `Fail`) and do
not throw. Each failure is a list of issues, and each response of a failure is a problem document.

This documentation describes cadence 0.1, a pre-release. The API can change before 1.0.

## Sections

| Section | What it has | For |
|---|---|---|
| [Getting started](getting-started/README.md) | Install cadence, make the first service, and learn the layout of a project. | A new user, in the first hour |
| [Tutorial](tutorial/README.md) | Build one service step by step. The code of each step is in `examples/tutorial`. | A new user, in the first day |
| [Concepts](concepts/README.md) | One idea for each page. | A user who wants to understand |
| [Guides](guides/README.md) | One feature for each page: when to use it, the setup, the options, the issues and statuses, the tests and the limits. | A user with a task |
| [Testing](testing/README.md) | The `Mk*` and `Fake*` kit, contract tests, convention checks and conformance suites. | A user who writes tests |
| [Operations](operations/README.md) | Logs, metrics, health, traces, OpenTelemetry and production. | A user who runs a service |
| [Runtimes](runtimes/README.md) | shelf and containers, AWS Lambda, dart_frog, relic and `cadence_server`. | A user who deploys |
| [Clients](clients/README.md) | OpenAPI and the other exports, the Dart client through `cadence_treble`, and shared contracts. | The authors of clients |
| [Reference](reference/README.md) | Tables that the code generates, the CLI, `cadence.yaml` and the glossary. | Everyone, to look a fact up |
| [Cookbook](cookbook/README.md) | Complete recipes. Each recipe is tested in `examples/cookbook`. | A user with a known problem |
| [Migration](migration/README.md) | From shelf, from dart_frog, to generated contracts, and between versions. | A user with an existing service |
| [Contributing](contributing/README.md) | The rules of the code and of the documentation, and how to check them. | The authors of cadence |

## A reading order for a new user

1. [Getting started](getting-started/README.md): install cadence and serve the first request.
2. [Tutorial](tutorial/README.md): build a complete service, one step at a time.
3. [Concepts](concepts/README.md): the ideas behind the tutorial.
4. [Guides](guides/README.md) and [Testing](testing/README.md): one feature at a time, when you need it.
5. [Runtimes](runtimes/README.md) and [Operations](operations/README.md): deploy and run the service.

Use the [Reference](reference/README.md) to look a fact up, and the [Cookbook](cookbook/README.md) for complete
recipes.
