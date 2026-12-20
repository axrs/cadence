# cadence_io

The parts of a cadence server that use `dart:io` and no web framework: the client address, the log outputs and the
trace store of files. Each server adapter uses them, so each adapter decides the client address, writes logs and
keeps traces in the same way.

## What it does

- **`ClientIp`.** The address of the client, and whether it used HTTPS. The default trusts no header. Behind
  proxies, use `ClientIp.fromForwarded(trustedHops: n)`.
- **`LogOutputs`.** The standard output, the standard error and a file, for `LogPolicy(outputs: …)`.
- **`FileTraceStore`.** Keeps the traces of requests as JSON files in a folder.

## Install

Add the package to the dependencies of the service:

```yaml
dependencies:
  cadence_io: ^1.0.0
```

The package is not on pub.dev yet. Until then, `pubspec_overrides.yaml` gives the path of a checkout: see
[Add a package of cadence](../../documentation/getting-started/installation.md#add-a-package-of-cadence). After that,
`dart pub add cadence_io` adds it.

## Example

Write all logs to the standard output, and the warnings also to a file:

<!-- sample: ../../documentation/samples/lib/operations/logs.dart#outputs -->
```dart
/// JSON lines for a collector at `info`, and text lines for a person at `warn`. A text longer than 120 characters
/// is cut.
Observability observabilityOf({required LineWriter collector, required LineWriter person}) => Observability(
  logs: LogPolicy(
    outputs: [
      LogOutput(write: collector),
      LogOutput(write: person, format: .text, minLevel: .warn),
    ],
  ),
  redaction: const Redaction.standard(maxValueLength: 120),
);
```

[example/README.md](example/README.md) has one more example. An app that serves with shelf does not need to
import this package: `cadence_shelf` exports each type again. An app on relic imports it for `ClientIp`.

## Its place in the packages

- It depends on `cadence` and `cadence_contract`.
- It imports `dart:io`, but no web framework: it does not import `shelf` or `dart_frog`.
- `cadence_shelf`, `cadence_relic` and `cadence_dart_frog` use it.

`dart run tool/check_imports.dart` checks the rules of the packages. See
[Packages](../../documentation/reference/packages.md).

## Documentation

- [Logs](../../documentation/operations/logs.md) and [Traces](../../documentation/operations/traces.md)
- [The checklist for production](../../documentation/operations/production.md): the client address behind a proxy
