# Testing

The `Mk*` and `Fake*` kit, contract tests, convention checks and conformance suites.

For: A user who writes tests. This section describes cadence 0.1, a pre-release. Back to the [documentation home](../README.md).

## Pages

| Page | What it is for |
|---|---|
| [Testing handlers with MkApp](handlers.md) | Send requests through the engine in memory, with mocks of the dependencies |
| [Testing effects, jobs and webhooks](effects-and-jobs.md) | Check the recorded effects, the outbox and its relay, the jobs and the deliveries of a provider |
| [Contract tests and snapshots](contracts.md) | Round trips, wrong inputs, property tests, snapshots of the API, and each version and codec |
| [Convention checks and coverage](conventions.md) | One check for each convention, the node and issue coverage, and the telemetry |
| [Conformance suites for adapters and stores](conformance.md) | Check a runtime adapter or a store against the same suite as cadence, and test on AWS Lambda |
| [The mock server for front-end teams](mock-server.md) | Serve documented responses of each endpoint with `cadence mock`, and choose one with `Prefer` |

