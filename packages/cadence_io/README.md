# cadence_io

The parts of a cadence server that use `dart:io` and no web framework. The shelf, relic and `cadence_server`
adapters use them, so each adapter decides the client address, writes logs and keeps traces in the same way.

Status: **pre-release**.

- `ClientIp`: the address of the client and whether it used HTTPS, from a `ConnectionView`. The default trusts no
  header. Behind proxies, use `ClientIp.fromForwarded(trustedHops: n)`.
- `LogOutputs`: the standard output, the standard error and a file, for `LogPolicy(outputs: …)`.
- `FileTraceStore`: keeps traces as JSON files in a folder.

An app that serves with shelf does not need to import this package: `cadence_shelf` exports each type again.
